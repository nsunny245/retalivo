-- POS-01: final invoice, recorded payment and stock/COGS post atomically.
begin;
create function public.can_checkout(org uuid,branch uuid) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.branches b join public.memberships m on m.organization_id=b.organization_id where b.organization_id=org and b.id=branch and m.user_id=auth.uid() and (m.role='owner' or(m.role in ('manager','cashier') and public.has_branch_access(org,branch))))
$$;
create function public.checkout_writable(org uuid,branch uuid) returns boolean language sql stable security definer set search_path='' as $$
 select public.can_checkout(org,branch) and exists(select 1 from public.organizations o join public.subscriptions s on s.organization_id=o.id join public.branches b on b.organization_id=o.id where o.id=org and b.id=branch and b.archived_at is null and o.status='active' and s.state in ('trial','active','grace') and s.expires_at>now())
$$;
alter table public.sales add column invoice_number text,add column organization_name text,add column branch_name text,add column subtotal_paisa bigint,add column discount_paisa bigint not null default 0,add column discount_reason text not null default '',add column customer_name text not null default '',add column customer_reference text not null default '',add column cash_tendered_paisa bigint,add column change_paisa bigint not null default 0,add column record_source text not null default 'legacy' check(record_source in ('legacy','checkout'));
update public.sales s set organization_name=o.name,branch_name=b.name,subtotal_paisa=s.total_paisa,invoice_number='LEGACY-'||s.id::text from public.organizations o,public.branches b where s.organization_id=o.id and b.id=s.branch_id;
alter table public.sales alter column invoice_number set not null,alter column organization_name set not null,alter column branch_name set not null,alter column subtotal_paisa set not null;
create unique index sales_invoice_number on public.sales(organization_id,invoice_number);
create index sales_branch_history on public.sales(organization_id,branch_id,created_at desc,id);
alter table public.sale_lines add column product_name text,add column sku_snapshot text,add column size_snapshot text,add column color_snapshot text,add column line_discount_paisa bigint not null default 0,add column line_total_paisa numeric(30,0);
update public.sale_lines l set product_name=p.name,sku_snapshot=p.sku,size_snapshot=p.size,color_snapshot=p.color,line_total_paisa=l.quantity::numeric*l.price_paisa from public.products p where p.organization_id=l.organization_id and p.id=l.product_id;
-- Move historical cost out of client-readable sale lines before cashier access is added.
create table inventory_private.sale_costs(
 line_id uuid primary key references public.sale_lines(id),organization_id uuid not null,sale_id uuid not null,product_id uuid not null,total_cost_paisa numeric(30,0) not null check(total_cost_paisa>=0),estimated boolean not null,
 foreign key(organization_id,sale_id) references public.sales(organization_id,id),foreign key(organization_id,product_id) references public.products(organization_id,id)
);
insert into inventory_private.sale_costs select id,organization_id,sale_id,product_id,quantity::numeric*cost_paisa,true from public.sale_lines;
alter table public.sale_lines drop column cost_paisa;
create table inventory_private.sale_intents(sale_id uuid primary key references public.sales(id),payload jsonb not null);
create table inventory_private.invoice_counters(organization_id uuid primary key references public.organizations(id),last_number bigint not null);
create table public.sale_payments(
 id uuid primary key,organization_id uuid not null,sale_id uuid not null,method text not null check(method in ('cash','card','bank_transfer')),amount_paisa bigint not null check(amount_paisa>=0),tendered_paisa bigint not null check(tendered_paisa>=amount_paisa),change_paisa bigint not null check(change_paisa=tendered_paisa-amount_paisa),reference text not null check(length(reference)<=80),recorded_at timestamptz not null,
 unique(organization_id,sale_id),foreign key(organization_id,sale_id) references public.sales(organization_id,id),check(method='cash' or change_paisa=0)
);
alter table inventory_private.sale_costs enable row level security;
alter table inventory_private.sale_intents enable row level security;
alter table inventory_private.invoice_counters enable row level security;
alter table public.sale_payments enable row level security;
revoke all on all tables in schema inventory_private from public,anon,authenticated;
revoke all on public.sale_payments from anon,authenticated;grant select on public.sale_payments to authenticated;
create policy sale_branch_read on public.sales for select to authenticated using(public.can_checkout(organization_id,branch_id));
create policy sale_line_branch_read on public.sale_lines for select to authenticated using(exists(select 1 from public.sales s where s.organization_id=sale_lines.organization_id and s.id=sale_lines.sale_id and public.can_checkout(s.organization_id,s.branch_id)));
create policy sale_payment_branch_read on public.sale_payments for select to authenticated using(exists(select 1 from public.sales s where s.organization_id=sale_payments.organization_id and s.id=sale_payments.sale_id and public.can_checkout(s.organization_id,s.branch_id)));
create trigger sale_immutable before update or delete on public.sales for each row execute function inventory_private.immutable();
create trigger sale_line_immutable before update or delete on public.sale_lines for each row execute function inventory_private.immutable();
create trigger sale_payment_immutable before update or delete on public.sale_payments for each row execute function inventory_private.immutable();
create trigger sale_cost_immutable before update or delete on inventory_private.sale_costs for each row execute function inventory_private.immutable();
create trigger sale_intent_immutable before update or delete on inventory_private.sale_intents for each row execute function inventory_private.immutable();

create function public.checkout_items(org uuid,branch uuid,search_text text default '',page_number integer default 1,scan_only boolean default false) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare rows jsonb;total integer;begin
 if not public.can_checkout(org,branch) then raise exception 'Assigned cashier, manager or owner permission required.' using errcode='42501';end if;
 if search_text is null or length(search_text)>120 or page_number is null or page_number not between 1 and 100000 or scan_only is null then raise exception 'Check checkout search filters.' using errcode='22023';end if;
 with matched as materialized(select p.* from public.products p join public.product_styles s on s.organization_id=p.organization_id and s.id=p.style_id where p.organization_id=org and p.active and s.active and(case when scan_only then search_text<>'' and (upper(btrim(p.sku))=upper(btrim(search_text)) or upper(btrim(p.barcode))=upper(btrim(search_text))) else search_text='' or strpos(lower(p.name||' '||coalesce(p.sku,'')||' '||coalesce(p.barcode,'')||' '||p.size||' '||p.color),lower(btrim(search_text)))>0 end)),paged as(select * from matched order by name,size,color,id limit 24 offset(page_number-1)*24)
 select (select count(*) from matched),coalesce(jsonb_agg(jsonb_build_object('id',p.id,'name',p.name,'sku',p.sku,'barcode',p.barcode,'size',p.size,'color',p.color,'pricePaisa',p.price_paisa,'version',p.version,'quantity',q.quantity) order by p.name,p.size,p.color,p.id),'[]') into total,rows from paged p cross join lateral(select coalesce(sum(quantity),0) quantity from public.stock_movements where organization_id=org and branch_id=branch and product_id=p.id)q;
 return jsonb_build_object('rows',rows,'total',total);
end$$;

create function public.finalize_checkout(org uuid,branch uuid,sale uuid,lines jsonb,discount bigint,discount_note text,payment_method text,tendered bigint,payment_reference text,customer text,customer_ref text) returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare item jsonb;normalized jsonb:='[]';stock_lines jsonb:='[]';intent_payload jsonb;p public.products%rowtype;v uuid;qty integer;price bigint;ver integer;subtotal numeric:=0;total bigint;allocated bigint:=0;remainder bigint;line_discount bigint;line_id uuid;invoice text;number bigint;stamp timestamptz;estimated_cost boolean;begin
 perform 1 from public.organizations where id=org for update;
 if not public.can_checkout(org,branch) then raise exception 'Assigned cashier, manager or owner permission required.' using errcode='42501';end if;
 if sale is null or jsonb_typeof(lines) is distinct from 'array' or discount is null or discount not between 0 and 999999999999 or discount_note is null or length(btrim(discount_note))>300 or payment_method is null or payment_method not in ('cash','card','bank_transfer') or tendered is null or tendered not between 0 and 999999999999 or payment_reference is null or length(btrim(payment_reference))>80 or customer is null or length(btrim(customer))>120 or customer_ref is null or length(btrim(customer_ref))>80 or (btrim(customer)='' and btrim(customer_ref)<>'') then raise exception 'Check checkout, payment and customer details.' using errcode='22023';end if;
 if jsonb_array_length(lines) not between 1 and 25 then raise exception 'Choose 1–25 distinct variants.' using errcode='22023';end if;
 for item in select value from jsonb_array_elements(lines) loop
  if jsonb_typeof(item) is distinct from 'object' or exists(select 1 from jsonb_object_keys(item)k where k not in ('variantId','quantity','expectedPricePaisa','expectedVersion')) then raise exception 'Invalid checkout line fields.' using errcode='22023';end if;
  begin
   v:=(item->>'variantId')::uuid;
   if item->>'quantity' is null or item->>'quantity' !~ '^[0-9]+$' or item->>'expectedPricePaisa' is null or item->>'expectedPricePaisa' !~ '^[0-9]+$' or item->>'expectedVersion' is null or item->>'expectedVersion' !~ '^[0-9]+$' then raise exception 'Invalid price or quantity';end if;
   qty:=(item->>'quantity')::integer;price:=(item->>'expectedPricePaisa')::bigint;ver:=(item->>'expectedVersion')::integer;
  exception when others then raise exception 'Use valid items, whole quantities and price snapshots.' using errcode='22023';end;
  if v is null or qty not between 1 and 1000000 or price not between 1 and 99999999999 or ver<1 or exists(select 1 from jsonb_array_elements(normalized)x where x->>'variantId'=v::text) then raise exception 'Check item limits and duplicate variants.' using errcode='22023';end if;
  normalized:=normalized||jsonb_build_array(jsonb_build_object('variantId',v,'quantity',qty,'expectedPricePaisa',price,'expectedVersion',ver));
 end loop;
 select jsonb_agg(value order by value->>'variantId') into normalized from jsonb_array_elements(normalized);
 intent_payload:=jsonb_build_object('org',org,'branch',branch,'lines',normalized,'discount',discount,'discountReason',btrim(discount_note),'method',payment_method,'tendered',tendered,'paymentReference',btrim(payment_reference),'customer',btrim(customer),'customerReference',btrim(customer_ref));
 if exists(select 1 from public.sales where id=sale or (organization_id=org and idempotency_key=sale)) then
  if exists(select 1 from public.sales s join inventory_private.sale_intents i on i.sale_id=s.id where s.id=sale and s.organization_id=org and s.created_by=auth.uid() and i.payload=intent_payload) then return jsonb_build_object('id',sale,'replayed',true);end if;
  raise exception 'Checkout reference already used with different details.' using errcode='23514';end if;
 perform public.lock_staff_subscription(org);
 if not exists(select 1 from public.branches where organization_id=org and id=branch and archived_at is null) then raise exception 'Choose an active branch.' using errcode='42501';end if;
 if discount>0 and (not public.can_manage_attendance(org,branch) or length(btrim(discount_note))<5) then raise exception 'Discounts require an assigned manager or owner and a reason of at least five characters.' using errcode='42501';end if;
 if (select count(*) from public.sales where organization_id=org and created_by=auth.uid() and created_at>clock_timestamp()-interval '1 minute')>=60 then raise exception 'Too many checkouts. Wait a minute.' using errcode='22023';end if;
 -- Catalog mutations use this organization mutex too; version/price checks stay valid.
 update public.organizations set inventory_revision=inventory_revision+1 where id=org;
 for item in select value from jsonb_array_elements(normalized) loop
  select * into p from public.products where organization_id=org and id=(item->>'variantId')::uuid;
  if p.id is null or not p.active or not exists(select 1 from public.product_styles where organization_id=org and id=p.style_id and active) then raise exception 'Choose active items in this organization.' using errcode='23514';end if;
  if p.price_paisa<>(item->>'expectedPricePaisa')::bigint or p.version<>(item->>'expectedVersion')::integer then raise exception 'An item changed after it was added. Refresh the item and review checkout again.' using errcode='23514';end if;
  subtotal:=subtotal+p.price_paisa::numeric*(item->>'quantity')::integer;
  stock_lines:=stock_lines||jsonb_build_array(jsonb_build_object('variantId',p.id,'quantity',-(item->>'quantity')::integer));
 end loop;
 if subtotal>999999999999 or discount>subtotal then raise exception 'Invoice limit is PKR 9,999,999,999.99; discount cannot exceed subtotal.' using errcode='22023';end if;
 total:=subtotal-discount;
 if tendered<total or(payment_method<>'cash' and tendered<>total) then raise exception 'Cash tendered must cover the total; card/bank recorded payment must equal the total.' using errcode='22023';end if;
 insert into inventory_private.invoice_counters values(org,1) on conflict(organization_id) do update set last_number=invoice_counters.last_number+1 returning last_number into number;
 invoice:='RT-'||lpad(number::text,greatest(8,length(number::text)),'0');stamp:=clock_timestamp();
 insert into public.sales(id,organization_id,branch_id,idempotency_key,total_paisa,method,created_by,created_at,invoice_number,organization_name,branch_name,subtotal_paisa,discount_paisa,discount_reason,customer_name,customer_reference,cash_tendered_paisa,change_paisa,record_source)
 select sale,org,branch,sale,total,payment_method,auth.uid(),stamp,invoice,o.name,b.name,subtotal::bigint,discount,btrim(discount_note),btrim(customer),btrim(customer_ref),tendered,tendered-total,'checkout' from public.organizations o,public.branches b where o.id=org and b.id=branch;
 perform inventory_private.post_document(org,branch,sale,'sale',stock_lines,'Checkout invoice '||invoice,sale);
 -- Allocate invoice discount in paisa, then distribute the exact remainder in variant-ID order.
 select coalesce(sum(floor(discount::numeric*(x->>'expectedPricePaisa')::bigint*(x->>'quantity')::integer/subtotal)),0)::bigint into allocated from jsonb_array_elements(normalized)x;
 remainder:=discount-allocated;
 for item in select value from jsonb_array_elements(normalized) loop
  v:=(item->>'variantId')::uuid;qty:=(item->>'quantity')::integer;price:=(item->>'expectedPricePaisa')::bigint;line_id:=gen_random_uuid();
  line_discount:=floor(discount::numeric*price*qty/subtotal)::bigint;
  if remainder>0 then line_discount:=line_discount+1;remainder:=remainder-1;end if;
  -- The valuation event describes post-deduction state; preserve pre-depletion estimates via the latest prior event/cutover.
  select coalesce((select e.estimated from inventory_private.valuation_events e join public.stock_movements m on m.id=e.movement_id where e.organization_id=org and e.branch_id=branch and e.product_id=v and m.document_id<>sale order by m.ledger_sequence desc nulls last limit 1),(select c.quantity>0 from inventory_private.valuation_cutover c where c.organization_id=org and c.branch_id=branch and c.product_id=v),false) into estimated_cost;
  insert into public.sale_lines(id,organization_id,sale_id,product_id,quantity,price_paisa,product_name,sku_snapshot,size_snapshot,color_snapshot,line_discount_paisa,line_total_paisa)
  select line_id,org,sale,v,qty,price,name,sku,size,color,line_discount,qty::bigint*price-line_discount from public.products where organization_id=org and id=v;
  insert into inventory_private.sale_costs select line_id,org,sale,v,-e.value_delta_paisa,estimated_cost from public.stock_movements m join inventory_private.valuation_events e on e.movement_id=m.id where m.organization_id=org and m.document_id=sale and m.product_id=v;
  if not found then raise exception 'Sale cost snapshot unavailable.' using errcode='23514';end if;
 end loop;
 insert into public.sale_payments values(sale,org,sale,payment_method,total,tendered,tendered-total,btrim(payment_reference),stamp);
 insert into inventory_private.sale_intents values(sale,intent_payload);
 insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(org,auth.uid(),'pos.checkout_finalized',sale,case when discount>0 then btrim(discount_note) else 'Checkout invoice '||invoice end);
 return jsonb_build_object('id',sale,'replayed',false);
end$$;

create function public.checkout_receipt(org uuid,sale uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare s public.sales%rowtype;items jsonb;payment jsonb;cost numeric;begin
 select * into s from public.sales where organization_id=org and id=sale;
 if s.id is null or not public.can_checkout(org,s.branch_id) then raise exception 'Receipt unavailable.' using errcode='42501';end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',l.id,'variantId',l.product_id,'name',l.product_name,'sku',l.sku_snapshot,'size',l.size_snapshot,'color',l.color_snapshot,'quantity',l.quantity,'unitPricePaisa',l.price_paisa::text,'discountPaisa',l.line_discount_paisa::text,'totalPaisa',l.line_total_paisa::text)||case when public.is_owner(org) then jsonb_build_object('costPaisa',c.total_cost_paisa::text,'estimatedCost',c.estimated) else '{}'::jsonb end order by l.product_id,l.id),'[]'),coalesce(sum(c.total_cost_paisa),0) into items,cost from public.sale_lines l left join inventory_private.sale_costs c on c.line_id=l.id where l.organization_id=org and l.sale_id=sale;
 select jsonb_build_object('method',method,'amountPaisa',amount_paisa::text,'tenderedPaisa',tendered_paisa::text,'changePaisa',change_paisa::text,'reference',reference,'recordedAt',recorded_at) into payment from public.sale_payments where organization_id=org and sale_id=sale;
 return jsonb_build_object('id',s.id,'invoice',s.invoice_number,'organization',s.organization_name,'branchId',s.branch_id,'branch',s.branch_name,'actorId',s.created_by,'postedAt',s.created_at,'timezone',(select timezone from public.organizations where id=org),'subtotalPaisa',s.subtotal_paisa::text,'discountPaisa',s.discount_paisa::text,'discountReason',s.discount_reason,'totalPaisa',s.total_paisa::text,'customer',s.customer_name,'customerReference',s.customer_reference,'source',s.record_source,'lines',items,'payment',payment)||case when public.is_owner(org) then jsonb_build_object('costPaisa',cost::text) else '{}'::jsonb end;
end$$;
create function public.checkout_history(org uuid,branch uuid,search_text text default '',page_number integer default 1) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare rows jsonb;total integer;begin
 if not public.can_checkout(org,branch) then raise exception 'Checkout branch permission required.' using errcode='42501';end if;
 if search_text is null or length(search_text)>120 or page_number is null or page_number not between 1 and 100000 then raise exception 'Check invoice history filters.' using errcode='22023';end if;
 with matched as materialized(select * from public.sales s where s.organization_id=org and s.branch_id=branch and (search_text='' or strpos(lower(s.invoice_number||' '||s.id::text||' '||s.customer_name||' '||s.customer_reference),lower(btrim(search_text)))>0)),paged as(select * from matched order by created_at desc,id desc limit 20 offset(page_number-1)*20)
 select (select count(*) from matched),coalesce(jsonb_agg(jsonb_build_object('id',id,'invoice',invoice_number,'postedAt',created_at,'customer',customer_name,'totalPaisa',total_paisa::text,'method',method,'source',record_source) order by created_at desc,id desc),'[]') into total,rows from paged;
 return jsonb_build_object('rows',rows,'total',total);
end$$;
revoke all on function public.can_checkout(uuid,uuid),public.checkout_writable(uuid,uuid),public.checkout_items(uuid,uuid,text,integer,boolean),public.finalize_checkout(uuid,uuid,uuid,jsonb,bigint,text,text,bigint,text,text,text),public.checkout_receipt(uuid,uuid),public.checkout_history(uuid,uuid,text,integer) from public,anon;
grant execute on function public.can_checkout(uuid,uuid),public.checkout_writable(uuid,uuid),public.checkout_items(uuid,uuid,text,integer,boolean),public.finalize_checkout(uuid,uuid,uuid,jsonb,bigint,text,text,bigint,text,text,text),public.checkout_receipt(uuid,uuid),public.checkout_history(uuid,uuid,text,integer) to authenticated;
revoke all on all functions in schema inventory_private from public,anon,authenticated;
commit;
