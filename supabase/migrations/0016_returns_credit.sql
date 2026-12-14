-- POS-02: linked returns, original-cost restocking and invoice credit reconciliation.
begin;
create table public.credit_customers(
 id uuid primary key,organization_id uuid not null,branch_id uuid not null,name text not null check(length(btrim(name)) between 2 and 120),reference text not null check(length(btrim(reference)) between 1 and 80),created_by uuid not null references auth.users(id),created_at timestamptz not null default clock_timestamp(),
 unique(organization_id,branch_id,id),foreign key(organization_id,branch_id) references public.branches(organization_id,id)
);
create unique index credit_customer_reference on public.credit_customers(organization_id,branch_id,upper(btrim(reference)));
alter table public.sales add column credit_customer_id uuid,add foreign key(organization_id,branch_id,credit_customer_id) references public.credit_customers(organization_id,branch_id,id);
alter table public.sales drop constraint sales_method_check;
alter table public.sales add constraint sales_method_check check(method in ('cash','card','bank_transfer','credit'));
create table public.credit_payments(
 id uuid primary key,organization_id uuid not null,sale_id uuid not null,amount_paisa bigint not null check(amount_paisa between 1 and 999999999999),method text not null check(method in ('cash','card','bank_transfer')),reference text not null check(length(reference)<=80),reason text not null check(length(btrim(reason)) between 5 and 300),actor_id uuid not null references auth.users(id),posted_at timestamptz not null default clock_timestamp(),
 foreign key(organization_id,sale_id) references public.sales(organization_id,id)
);
create index sales_credit_customer on public.sales(organization_id,credit_customer_id,created_at desc) where credit_customer_id is not null;
alter table public.sales add check((method='credit')=(credit_customer_id is not null));
alter table public.sale_lines add unique(organization_id,id);
create index credit_payment_invoice on public.credit_payments(organization_id,sale_id,posted_at);
create table public.sale_returns(
 id uuid primary key,organization_id uuid not null,sale_id uuid not null,branch_id uuid not null,actor_id uuid not null references auth.users(id),reason text not null check(length(btrim(reason)) between 5 and 300),return_paisa bigint not null check(return_paisa>=0),credit_applied_paisa bigint not null check(credit_applied_paisa>=0),refund_paisa bigint not null check(refund_paisa>=0),refund_method text not null check(refund_method in ('none','cash','card','bank_transfer')),reference text not null check(length(reference)<=80),posted_at timestamptz not null default clock_timestamp(),
 unique(organization_id,id),foreign key(organization_id,sale_id) references public.sales(organization_id,id),foreign key(organization_id,branch_id) references public.branches(organization_id,id),check(return_paisa=credit_applied_paisa+refund_paisa),check((refund_paisa=0 and refund_method='none') or(refund_paisa>0 and refund_method<>'none'))
);
create index sale_return_invoice on public.sale_returns(organization_id,sale_id,posted_at);
create table public.sale_return_lines(
 organization_id uuid not null,return_id uuid not null,sale_line_id uuid not null references public.sale_lines(id),product_id uuid not null,quantity integer not null check(quantity between 1 and 1000000),restock integer not null check(restock>=0),damaged integer not null check(damaged>=0),discarded integer not null check(discarded>=0),value_paisa bigint not null check(value_paisa>=0),
 primary key(organization_id,return_id,sale_line_id),foreign key(organization_id,return_id) references public.sale_returns(organization_id,id),foreign key(organization_id,product_id) references public.products(organization_id,id),check(quantity=restock+damaged+discarded)
);
alter table public.sale_return_lines drop constraint sale_return_lines_sale_line_id_fkey;
alter table public.sale_return_lines add foreign key(organization_id,sale_line_id) references public.sale_lines(organization_id,id);
create index returned_line_quantities on public.sale_return_lines(organization_id,sale_line_id);
create table inventory_private.return_costs(
 organization_id uuid not null,return_id uuid not null,sale_line_id uuid not null,total_cost_paisa numeric(30,0) not null,restock_cost_paisa numeric(30,0) not null,writeoff_cost_paisa numeric(30,0) not null,estimated boolean not null,
 primary key(organization_id,return_id,sale_line_id),foreign key(organization_id,return_id,sale_line_id) references public.sale_return_lines(organization_id,return_id,sale_line_id),check(total_cost_paisa=restock_cost_paisa+writeoff_cost_paisa and restock_cost_paisa>=0 and writeoff_cost_paisa>=0)
);
create table inventory_private.pos_intents(id uuid primary key,actor_id uuid not null,payload jsonb not null);
alter table inventory_private.pos_intents enable row level security;
alter table inventory_private.return_costs enable row level security;
alter table public.credit_customers enable row level security;revoke all on public.credit_customers from anon,authenticated;grant select on public.credit_customers to authenticated;
create policy pos_scoped_read on public.credit_customers for select to authenticated using(public.can_manage_attendance(organization_id,branch_id));
alter table public.credit_payments enable row level security;revoke all on public.credit_payments from anon,authenticated;grant select on public.credit_payments to authenticated;
create policy pos_scoped_read on public.credit_payments for select to authenticated using(exists(select 1 from public.sales s where s.organization_id=credit_payments.organization_id and s.id=credit_payments.sale_id and public.can_checkout(s.organization_id,s.branch_id)));
alter table public.sale_returns enable row level security;revoke all on public.sale_returns from anon,authenticated;grant select on public.sale_returns to authenticated;
create policy pos_scoped_read on public.sale_returns for select to authenticated using(public.can_checkout(organization_id,branch_id));
alter table public.sale_return_lines enable row level security;revoke all on public.sale_return_lines from anon,authenticated;grant select on public.sale_return_lines to authenticated;
create policy pos_scoped_read on public.sale_return_lines for select to authenticated using(exists(select 1 from public.sale_returns r where r.organization_id=sale_return_lines.organization_id and r.id=sale_return_lines.return_id and public.can_checkout(r.organization_id,r.branch_id)));
create trigger pos_immutable before update or delete on public.credit_customers for each row execute function inventory_private.immutable();
create trigger pos_immutable before update or delete on public.credit_payments for each row execute function inventory_private.immutable();
create trigger pos_immutable before update or delete on public.sale_returns for each row execute function inventory_private.immutable();
create trigger pos_immutable before update or delete on public.sale_return_lines for each row execute function inventory_private.immutable();
create trigger pos_immutable before update or delete on inventory_private.return_costs for each row execute function inventory_private.immutable();
create trigger pos_immutable before update or delete on inventory_private.pos_intents for each row execute function inventory_private.immutable();
revoke all on all tables in schema inventory_private from public,anon,authenticated;
create function public.create_credit_customer(org uuid,branch uuid,customer_id uuid,customer_name text,customer_ref text,post_reason text) returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare intent_payload jsonb;begin
 perform 1 from public.organizations where id=org for update;
 if not public.can_manage_attendance(org,branch) then raise exception 'Assigned manager or owner required.' using errcode='42501';end if;
 if customer_id is null or customer_name is null or length(btrim(customer_name)) not between 2 and 120 or customer_ref is null or length(btrim(customer_ref)) not between 1 and 80 or post_reason is null or length(btrim(post_reason)) not between 5 and 300 then raise exception 'Check customer name, unique reference and reason.' using errcode='22023';end if;
 intent_payload:=jsonb_build_object('org',org,'branch',branch,'name',btrim(customer_name),'reference',upper(btrim(customer_ref)),'reason',btrim(post_reason));
 if exists(select 1 from inventory_private.pos_intents where id=customer_id) then
  if exists(select 1 from inventory_private.pos_intents where id=customer_id and actor_id=auth.uid() and payload=intent_payload) then return jsonb_build_object('id',customer_id,'replayed',true);end if;
  raise exception 'Reference already used with different details.' using errcode='23514';end if;
 perform public.lock_staff_subscription(org);
 if not public.checkout_writable(org,branch) then raise exception 'Active branch required.' using errcode='42501';end if;
 if(select count(*) from public.credit_customers where organization_id=org and created_by=auth.uid() and created_at>clock_timestamp()-interval '1 minute')>=30 then raise exception 'Too many customer records. Wait a minute.' using errcode='22023';end if;
 insert into public.credit_customers values(customer_id,org,branch,btrim(customer_name),upper(btrim(customer_ref)),auth.uid(),clock_timestamp());
 insert into inventory_private.pos_intents values(customer_id,auth.uid(),intent_payload);
 insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(org,auth.uid(),'pos.customer_created',customer_id,btrim(post_reason));
 return jsonb_build_object('id',customer_id,'replayed',false);
end$$;

create function inventory_private.finalize_sale(org uuid,branch uuid,sale uuid,lines jsonb,discount bigint,discount_note text,payment_method text,tendered bigint,payment_reference text,customer text,customer_ref text,credit_customer uuid default null,deposit_method text default null,credit_note text default null) returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare item jsonb;normalized jsonb:='[]';stock_lines jsonb:='[]';intent_payload jsonb;p public.products%rowtype;v uuid;qty integer;price bigint;ver integer;subtotal numeric:=0;total bigint;allocated bigint:=0;remainder bigint;line_discount bigint;line_id uuid;invoice text;number bigint;stamp timestamptz;estimated_cost boolean;begin
 perform 1 from public.organizations where id=org for update;
 if not public.can_checkout(org,branch) then raise exception 'Assigned cashier, manager or owner permission required.' using errcode='42501';end if;
 if sale is null or jsonb_typeof(lines) is distinct from 'array' or discount is null or discount not between 0 and 999999999999 or discount_note is null or length(btrim(discount_note))>300 or payment_method is null or payment_method not in ('cash','card','bank_transfer','credit') or tendered is null or tendered not between 0 and 999999999999 or payment_reference is null or length(btrim(payment_reference))>80 or customer is null or length(btrim(customer))>120 or customer_ref is null or length(btrim(customer_ref))>80 or (btrim(customer)='' and btrim(customer_ref)<>'') then raise exception 'Check checkout, payment and customer details.' using errcode='22023';end if;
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
 if payment_method='credit' then
  if not public.can_manage_attendance(org,branch) then raise exception 'Credit checkout requires assigned manager or owner.' using errcode='42501';end if;
  if credit_customer is null or deposit_method is null or deposit_method not in ('cash','card','bank_transfer') or credit_note is null or length(btrim(credit_note)) not between 5 and 300 then raise exception 'Choose a credit customer, deposit method and credit reason.' using errcode='22023';end if;
  select name,reference into customer,customer_ref from public.credit_customers where organization_id=org and branch_id=branch and id=credit_customer;
  if not found then raise exception 'Customer unavailable in this branch.' using errcode='42501';end if;
 elsif credit_customer is not null or deposit_method is not null or credit_note is not null then raise exception 'Unexpected credit fields.' using errcode='22023';end if;
 intent_payload:=jsonb_build_object('org',org,'branch',branch,'lines',normalized,'discount',discount,'discountReason',btrim(discount_note),'method',payment_method,'tendered',tendered,'paymentReference',btrim(payment_reference),'customer',btrim(customer),'customerReference',btrim(customer_ref),'creditCustomer',credit_customer,'depositMethod',deposit_method,'creditReason',credit_note);
 if payment_method<>'credit' then intent_payload:=intent_payload-'creditCustomer'-'depositMethod'-'creditReason';end if;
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
 if (payment_method='credit' and tendered>total) or(payment_method<>'credit' and (tendered<total or(payment_method<>'cash' and tendered<>total))) then raise exception 'Cash tendered must cover the total; card/bank recorded payment must equal the total.' using errcode='22023';end if;
 insert into inventory_private.invoice_counters values(org,1) on conflict(organization_id) do update set last_number=invoice_counters.last_number+1 returning last_number into number;
 invoice:='RT-'||lpad(number::text,greatest(8,length(number::text)),'0');stamp:=clock_timestamp();
 insert into public.sales(id,organization_id,branch_id,idempotency_key,total_paisa,method,created_by,created_at,invoice_number,organization_name,branch_name,subtotal_paisa,discount_paisa,discount_reason,customer_name,customer_reference,cash_tendered_paisa,change_paisa,record_source,credit_customer_id)
 select sale,org,branch,sale,total,payment_method,auth.uid(),stamp,invoice,o.name,b.name,subtotal::bigint,discount,btrim(discount_note),btrim(customer),btrim(customer_ref),tendered,case when payment_method='credit' then 0 else tendered-total end,'checkout',credit_customer from public.organizations o,public.branches b where o.id=org and b.id=branch;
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
 if payment_method<>'credit' or tendered>0 then
  insert into public.sale_payments values(sale,org,sale,case when payment_method='credit' then deposit_method else payment_method end,case when payment_method='credit' then tendered else total end,tendered,case when payment_method='credit' then 0 else tendered-total end,btrim(payment_reference),stamp);
 end if;
 if payment_method='credit' then insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(org,auth.uid(),'pos.credit_sale',sale,btrim(credit_note));end if;
 insert into inventory_private.sale_intents values(sale,intent_payload);
 insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(org,auth.uid(),'pos.checkout_finalized',sale,case when discount>0 then btrim(discount_note) else 'Checkout invoice '||invoice end);
 return jsonb_build_object('id',sale,'replayed',false);
end$$;
create or replace function public.finalize_checkout(org uuid,branch uuid,sale uuid,lines jsonb,discount bigint,discount_note text,payment_method text,tendered bigint,payment_reference text,customer text,customer_ref text) returns jsonb language plpgsql volatile security definer set search_path='' as $$begin
 if payment_method='credit' then raise exception 'Use the credit checkout workflow.' using errcode='22023';end if;
 return inventory_private.finalize_sale(org,branch,sale,lines,discount,discount_note,payment_method,tendered,payment_reference,customer,customer_ref);
end$$;
create function public.finalize_credit_checkout(org uuid,branch uuid,sale uuid,lines jsonb,discount bigint,discount_note text,customer_id uuid,initial_paid bigint,deposit_method text,payment_reference text,post_reason text) returns jsonb language plpgsql volatile security definer set search_path='' as $$begin
 return inventory_private.finalize_sale(org,branch,sale,lines,discount,discount_note,'credit',initial_paid,payment_reference,'','',customer_id,deposit_method,post_reason);
end$$;

create function public.sale_account(org uuid,sale uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare s public.sales%rowtype;returned bigint;refunded bigint;paid bigint;outstanding bigint;begin
 select * into s from public.sales where organization_id=org and id=sale;
 if s.id is null or not public.can_checkout(org,s.branch_id) then raise exception 'Invoice unavailable.' using errcode='42501';end if;
 select coalesce(sum(return_paisa),0),coalesce(sum(refund_paisa),0) into returned,refunded from public.sale_returns where organization_id=org and sale_id=sale;
 select coalesce((select sum(amount_paisa) from public.sale_payments where organization_id=org and sale_id=sale),0)+coalesce((select sum(amount_paisa) from public.credit_payments where organization_id=org and sale_id=sale),0)-refunded into paid;
 outstanding:=s.total_paisa-returned-paid;
 return jsonb_build_object('originalPaisa',s.total_paisa::text,'returnedPaisa',returned::text,'netPaisa',(s.total_paisa-returned)::text,'paidPaisa',paid::text,'outstandingPaisa',outstanding::text,'refundedPaisa',refunded::text,'customerId',s.credit_customer_id,'isCredit',s.method='credit','reconciled',s.record_source<>'legacy' and paid>=0 and outstanding>=0 and paid+outstanding=s.total_paisa-returned,'legacy',s.record_source='legacy');
end$$;
create function inventory_private.calculate_return(org uuid,sale uuid,lines jsonb) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare s public.sales%rowtype;l public.sale_lines%rowtype;c inventory_private.sale_costs%rowtype;item jsonb;result jsonb:='[]';line_id uuid;good integer;bad integer;discard integer;qty integer;already bigint;return_value bigint;cost numeric;restock_value numeric;total bigint:=0;a jsonb;credit bigint;refund bigint;begin
 select * into s from public.sales where organization_id=org and id=sale;
 if s.id is null or s.record_source<>'checkout' then raise exception 'Only finalized linked checkout invoices can be returned.' using errcode='42501';end if;
 if jsonb_typeof(lines) is distinct from 'array' then raise exception 'Invalid return items.' using errcode='22023';end if;
 if jsonb_array_length(lines) not between 1 and 25 then raise exception 'Choose 1–25 distinct sold lines.' using errcode='22023';end if;
 for item in select value from jsonb_array_elements(lines) loop
  if jsonb_typeof(item) is distinct from 'object' or exists(select 1 from jsonb_object_keys(item)k where k not in ('saleLineId','restock','damaged','discarded')) then raise exception 'Invalid return fields.' using errcode='22023';end if;
  begin
   line_id:=(item->>'saleLineId')::uuid;
   if item->>'restock' is null or item->>'restock' !~ '^[0-9]+$' or item->>'damaged' is null or item->>'damaged' !~ '^[0-9]+$' or item->>'discarded' is null or item->>'discarded' !~ '^[0-9]+$' then raise exception 'Invalid quantities';end if;
   good:=(item->>'restock')::integer;bad:=(item->>'damaged')::integer;discard:=(item->>'discarded')::integer;
   if good::bigint+bad+discard not between 1 and 1000000 then raise exception 'Invalid quantity';end if;qty:=good+bad+discard;
  exception when others then raise exception 'Use whole quantities up to 1,000,000 units per sold line.' using errcode='22023';end;
  if line_id is null or exists(select 1 from jsonb_array_elements(result)x where x->>'saleLineId'=line_id::text) then raise exception 'Choose each sold line once.' using errcode='22023';end if;
  select * into l from public.sale_lines where organization_id=org and sale_id=sale and id=line_id;
  if l.id is null then raise exception 'Sold line unavailable.' using errcode='42501';end if;
  select coalesce(sum(quantity),0) into already from public.sale_return_lines where organization_id=org and sale_line_id=line_id;
  if already+qty>l.quantity then raise exception 'Returned quantity exceeds the remaining sold quantity. Refresh this invoice.' using errcode='23514';end if;
  select * into c from inventory_private.sale_costs sc where sc.line_id=l.id;
  if c.line_id is null then raise exception 'Original cost snapshot unavailable.' using errcode='23514';end if;
  return_value:=(round(l.line_total_paisa*(already+qty)/l.quantity,0)-round(l.line_total_paisa*already/l.quantity,0))::bigint;
  cost:=round(c.total_cost_paisa*(already+qty)/l.quantity,0)-round(c.total_cost_paisa*already/l.quantity,0);
  restock_value:=round(cost*good/qty,0);total:=total+return_value;
  result:=result||jsonb_build_array(jsonb_build_object('saleLineId',line_id,'variantId',l.product_id,'name',l.product_name,'sku',l.sku_snapshot,'quantity',qty,'restock',good,'damaged',bad,'discarded',discard,'valuePaisa',return_value::text,'costPaisa',cost::text,'restockCostPaisa',restock_value::text,'estimatedCost',c.estimated));
 end loop;
 select jsonb_agg(value order by value->>'saleLineId') into result from jsonb_array_elements(result);
 a:=public.sale_account(org,sale);credit:=least(total,(a->>'outstandingPaisa')::bigint);refund:=total-credit;
 return jsonb_build_object('lines',result,'returnPaisa',total::text,'creditAppliedPaisa',credit::text,'refundPaisa',refund::text);
end$$;
create function public.quote_sale_return(org uuid,sale uuid,lines jsonb) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare s public.sales%rowtype;q jsonb;begin
 select * into s from public.sales where organization_id=org and id=sale;
 if s.id is null or not public.can_manage_attendance(org,s.branch_id) then raise exception 'Assigned manager or owner required for returns.' using errcode='42501';end if;
 q:=inventory_private.calculate_return(org,sale,lines);
 return jsonb_set(q,'{lines}',(select jsonb_agg(value-'costPaisa'-'restockCostPaisa'-'estimatedCost') from jsonb_array_elements(q->'lines')));
end$$;
create function public.post_sale_return(org uuid,sale uuid,return_id uuid,lines jsonb,expected_refund bigint,expected_credit bigint,refund_method text,reference text,post_reason text) returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare s public.sales%rowtype;canonical jsonb;intent_payload jsonb;q jsonb;item jsonb;stock_lines jsonb:='[]';begin
 perform 1 from public.organizations where id=org for update;
 if not public.is_owner(org) and not exists(select 1 from public.sales where organization_id=org and id=sale and public.can_manage_attendance(org,branch_id)) then raise exception 'Assigned manager or owner required for returns.' using errcode='42501';end if;
 select * into s from public.sales where organization_id=org and id=sale;
 if s.id is null then raise exception 'Invoice unavailable.' using errcode='42501';end if;
 if return_id is null or post_reason is null or length(btrim(post_reason)) not between 5 and 300 or expected_refund is null or expected_credit is null or expected_refund<0 or expected_credit<0 or refund_method is null or refund_method not in ('none','cash','card','bank_transfer') or reference is null or length(btrim(reference))>80 or jsonb_typeof(lines) is distinct from 'array' then raise exception 'Check return quantities, refund method, quote and reason.' using errcode='22023';end if;
 if jsonb_array_length(lines) not between 1 and 25 then raise exception 'Choose 1–25 sold lines.' using errcode='22023';end if;
 select jsonb_agg(value order by value->>'saleLineId') into canonical from jsonb_array_elements(lines);
 intent_payload:=jsonb_build_object('org',org,'sale',sale,'lines',canonical,'refund',expected_refund,'credit',expected_credit,'method',refund_method,'reference',btrim(reference),'reason',btrim(post_reason));
 if exists(select 1 from inventory_private.pos_intents where id=return_id) then
  if exists(select 1 from inventory_private.pos_intents where id=return_id and actor_id=auth.uid() and payload=intent_payload) then return jsonb_build_object('id',return_id,'saleId',sale,'replayed',true);end if;
  raise exception 'Return reference already used with different details.' using errcode='23514';end if;
 perform public.lock_staff_subscription(org);
 if not public.checkout_writable(org,s.branch_id) then raise exception 'Active invoice branch required.' using errcode='42501';end if;
 if(select count(*) from public.sale_returns where organization_id=org and actor_id=auth.uid() and posted_at>clock_timestamp()-interval '1 minute')>=30 then raise exception 'Too many returns. Wait a minute.' using errcode='22023';end if;
 -- Write the serialization row before calculation, including under stricter isolation.
 update public.organizations set inventory_revision=inventory_revision+1 where id=org;
 q:=inventory_private.calculate_return(org,sale,canonical);
 if (q->>'refundPaisa')::bigint<>expected_refund or(q->>'creditAppliedPaisa')::bigint<>expected_credit then raise exception 'Invoice balance changed. Refresh the return quote before recording a refund.' using errcode='23514';end if;
 if (expected_refund=0 and refund_method<>'none') or(expected_refund>0 and refund_method='none') then raise exception 'Choose a refund method only for an actual cash/card/bank refund.' using errcode='22023';end if;
 insert into public.sale_returns(id,organization_id,sale_id,branch_id,actor_id,reason,return_paisa,credit_applied_paisa,refund_paisa,refund_method,reference) values(return_id,org,sale,s.branch_id,auth.uid(),btrim(post_reason),(q->>'returnPaisa')::bigint,expected_credit,expected_refund,refund_method,btrim(reference));
 for item in select value from jsonb_array_elements(q->'lines') loop
  insert into public.sale_return_lines values(org,return_id,(item->>'saleLineId')::uuid,(item->>'variantId')::uuid,(item->>'quantity')::integer,(item->>'restock')::integer,(item->>'damaged')::integer,(item->>'discarded')::integer,(item->>'valuePaisa')::bigint);
  insert into inventory_private.return_costs values(org,return_id,(item->>'saleLineId')::uuid,(item->>'costPaisa')::numeric,(item->>'restockCostPaisa')::numeric,(item->>'costPaisa')::numeric-(item->>'restockCostPaisa')::numeric,(item->>'estimatedCost')::boolean);
  if(item->>'restock')::integer>0 then stock_lines:=stock_lines||jsonb_build_array(jsonb_build_object('variantId',item->>'variantId','quantity',(item->>'restock')::integer));end if;
 end loop;
 if jsonb_array_length(stock_lines)>0 then perform inventory_private.post_document(org,s.branch_id,return_id,'return',stock_lines,btrim(post_reason),return_id);end if;
 insert into inventory_private.pos_intents values(return_id,auth.uid(),intent_payload);
 insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(org,auth.uid(),'pos.return_posted',return_id,btrim(post_reason));
 return jsonb_build_object('id',return_id,'saleId',sale,'replayed',false);
end$$;
create unique index credit_payment_reference_once on public.credit_payments(organization_id,sale_id,method,upper(btrim(reference))) where reference<>'';
create function public.collect_credit_payment(org uuid,sale uuid,payment_id uuid,amount bigint,payment_method text,reference text,post_reason text) returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare s public.sales%rowtype;intent_payload jsonb;a jsonb;begin
 perform 1 from public.organizations where id=org for update;
 select * into s from public.sales where organization_id=org and id=sale;
 if s.id is null or s.method<>'credit' or not public.can_manage_attendance(org,s.branch_id) then raise exception 'Assigned manager or owner required for this credit invoice.' using errcode='42501';end if;
 if payment_id is null or amount is null or amount not between 1 and 999999999999 or payment_method is null or payment_method not in ('cash','card','bank_transfer') or reference is null or length(btrim(reference))>80 or post_reason is null or length(btrim(post_reason)) not between 5 and 300 then raise exception 'Check payment, reference and reason.' using errcode='22023';end if;
 intent_payload:=jsonb_build_object('org',org,'sale',sale,'amount',amount,'method',payment_method,'reference',btrim(reference),'reason',btrim(post_reason));
 if exists(select 1 from inventory_private.pos_intents where id=payment_id) then
  if exists(select 1 from inventory_private.pos_intents where id=payment_id and actor_id=auth.uid() and payload=intent_payload) then return jsonb_build_object('id',payment_id,'saleId',sale,'replayed',true);end if;
  raise exception 'Payment reference already used with different details.' using errcode='23514';end if;
 perform public.lock_staff_subscription(org);
 if not public.checkout_writable(org,s.branch_id) then raise exception 'Active invoice branch required.' using errcode='42501';end if;
 if(select count(*) from public.credit_payments where organization_id=org and actor_id=auth.uid() and posted_at>clock_timestamp()-interval '1 minute')>=60 then raise exception 'Too many payments. Wait a minute.' using errcode='22023';end if;
 update public.organizations set inventory_revision=inventory_revision+1 where id=org;
 a:=public.sale_account(org,sale);
 if not(a->>'reconciled')::boolean or amount>(a->>'outstandingPaisa')::bigint then raise exception 'Payment exceeds the current outstanding amount. Refresh the invoice.' using errcode='23514';end if;
 if btrim(reference)<>'' and exists(select 1 from public.sale_payments where organization_id=org and sale_id=sale and method=payment_method and upper(btrim(sale_payments.reference))=upper(btrim(collect_credit_payment.reference))) then raise exception 'This payment reference is already recorded on the invoice.' using errcode='23505';end if;
 insert into public.credit_payments(id,organization_id,sale_id,amount_paisa,method,reference,reason,actor_id) values(payment_id,org,sale,amount,payment_method,btrim(reference),btrim(post_reason),auth.uid());
 insert into inventory_private.pos_intents values(payment_id,auth.uid(),intent_payload);
 insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(org,auth.uid(),'pos.credit_payment_recorded',payment_id,btrim(post_reason));
 return jsonb_build_object('id',payment_id,'saleId',sale,'replayed',false);
end$$;

create or replace function inventory_private.post_document(org uuid,branch uuid,document uuid,movement_kind text,lines jsonb,post_reason text,source uuid default null) returns jsonb
language plpgsql volatile security definer set search_path='' as $$
declare item jsonb;normalized jsonb:='[]'::jsonb;payload jsonb;existing public.stock_documents%rowtype;p public.products%rowtype;variant uuid;delta integer;expected bigint;balance bigint;stamp timestamptz:=clock_timestamp();branch_name text;actor uuid:=auth.uid();begin
 perform 1 from public.organizations where id=org for update;
 if actor is null or not public.can_read_catalog(org) or not public.has_branch_access(org,branch) then raise exception 'Stock branch permission required.' using errcode='42501';end if;
 if movement_kind in ('opening','adjustment','return') and not public.is_owner(org) and not (
  (movement_kind='return' and exists(select 1 from public.sale_returns r where r.organization_id=org and r.id=document and r.branch_id=branch and r.actor_id=actor and public.can_manage_attendance(org,branch))) or movement_kind='adjustment' and exists(select 1 from public.inventory_count_decisions d join public.inventory_counts c on c.organization_id=d.organization_id and c.id=d.count_id where d.id=document and d.organization_id=org and c.branch_id=branch and d.decision='approve' and d.actor_id=actor and not c.requires_approval and public.can_read_stock(org,branch))
 ) then raise exception 'Owner permission required for this stock operation.' using errcode='42501';end if;
 if movement_kind in ('receipt','transfer') and not public.can_manage_attendance(org,branch) then raise exception 'Assigned manager or owner permission required.' using errcode='42501';end if;
 if document is null or movement_kind is null or movement_kind not in ('opening','receipt','sale','return','adjustment','transfer') or post_reason is null or length(btrim(post_reason)) not between 5 and 300 or jsonb_typeof(lines) is distinct from 'array' then raise exception 'Check the stock document, lines and reason.' using errcode='22023';end if;
 if jsonb_array_length(lines) not between 1 and 25 or (movement_kind not in ('opening','adjustment') and source is null) or (movement_kind in ('opening','adjustment') and source is not null) then raise exception 'Use 1–25 lines and the correct source document.' using errcode='22023';end if;
 for item in select value from jsonb_array_elements(lines) loop
  if jsonb_typeof(item) is distinct from 'object' or exists(select 1 from jsonb_object_keys(item) k where k not in ('variantId','quantity','expectedQuantity')) then raise exception 'Invalid stock line fields.' using errcode='22023';end if;
  begin
   variant:=(item->>'variantId')::uuid;
   if item->>'quantity' is null or item->>'quantity' !~ '^-?[0-9]+$' then raise exception 'Invalid quantity';end if;
   delta:=(item->>'quantity')::integer;expected:=(item->>'expectedQuantity')::bigint;
  exception when others then raise exception 'Use a valid variant and whole-unit quantities.' using errcode='22023';end;
  if variant is null or delta=0 or abs(delta::bigint)>1000000 or (expected is not null and expected not between 0 and 999999999999) or (movement_kind in ('opening','adjustment') and expected is null) then raise exception 'Use nonzero whole units up to 1,000,000 per line and a current expected balance.' using errcode='22023';end if;
  if exists(select 1 from jsonb_array_elements(normalized)x where x->>'variantId'=variant::text) then raise exception 'Each variant may occur only once in a document.' using errcode='22023';end if;
  normalized:=normalized||jsonb_build_array(jsonb_build_object('variantId',variant,'quantity',delta,'expectedQuantity',expected));
 end loop;
 select jsonb_agg(value order by value->>'variantId') into normalized from jsonb_array_elements(normalized);
 payload:=jsonb_build_object('branch',branch,'kind',movement_kind,'lines',normalized,'reason',btrim(post_reason),'source',source);
 -- Authorization, retries and balances all run while holding the organization lock.
 select * into existing from public.stock_documents where id=document;
 if existing.id is not null then
  if existing.organization_id=org and existing.actor_id=actor and existing.request_payload=payload then return jsonb_build_object('id',existing.id,'postedAt',existing.posted_at,'replayed',true);end if;
  raise exception 'This stock reference was already used with different details.' using errcode='23514';
 end if;
 perform public.lock_staff_subscription(org);
 if not exists(select 1 from public.branches where organization_id=org and id=branch and archived_at is null) then raise exception 'Choose an active branch in this organization.' using errcode='42501';end if;
 if movement_kind in ('opening','adjustment') and (select count(*) from public.stock_documents where organization_id=org and actor_id=actor and kind in ('opening','adjustment') and posted_at>clock_timestamp()-interval '1 minute')>=60 then raise exception 'Too many manual stock documents. Wait a minute before posting again.' using errcode='22023';end if;
 if source is not null and exists(select 1 from public.stock_documents where organization_id=org and branch_id=branch and kind=movement_kind and source_id=source) then raise exception 'This source document has already posted stock.' using errcode='23514';end if;
 -- Write the serialization row before reading balances, also guarding stricter isolation.
 update public.organizations set inventory_revision=inventory_revision+1 where id=org;
 for item in select value from jsonb_array_elements(normalized) loop
  variant:=(item->>'variantId')::uuid;delta:=(item->>'quantity')::integer;expected:=(item->>'expectedQuantity')::bigint;
  select * into p from public.products where organization_id=org and id=variant;
  if p.id is null then raise exception 'Variant unavailable in this organization.' using errcode='42501';end if;
  if movement_kind in ('opening','receipt','sale') and (not p.active or not exists(select 1 from public.product_styles where organization_id=org and id=p.style_id and active)) then raise exception 'Choose an active product and variant.' using errcode='23514';end if;
  select coalesce(sum(quantity),0) into balance from public.stock_movements where organization_id=org and branch_id=branch and product_id=variant;
  if expected is not null and expected<>balance then raise exception 'Stock changed after this form loaded. Refresh the balance before posting.' using errcode='23514';end if;
 end loop;
 select name into branch_name from public.branches where organization_id=org and id=branch;
 stamp:=clock_timestamp();
 insert into public.stock_documents(id,organization_id,branch_id,kind,source_id,actor_id,reason,branch_name,request_payload,posted_at) values(document,org,branch,movement_kind,source,actor,btrim(post_reason),branch_name,payload,stamp);
 for item in select value from jsonb_array_elements(normalized) loop
  insert into public.stock_movements(organization_id,branch_id,product_id,quantity,kind,reference,document_id) values(org,branch,(item->>'variantId')::uuid,(item->>'quantity')::integer,movement_kind,document,document);
 end loop;
 insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(org,actor,'inventory.'||movement_kind||'_posted',document,btrim(post_reason));
 return jsonb_build_object('id',document,'postedAt',stamp,'replayed',false);
end$$;

create or replace function inventory_private.value_movement() returns trigger language plpgsql security definer set search_path='' as $$
declare previous_quantity bigint:=new.balance_after-new.quantity;previous_value numeric:=0;change_value numeric;after_value numeric;cost bigint;is_estimated boolean:=false;basis text;is_receipt boolean:=false;begin
 select value_paisa,estimated into previous_value,is_estimated from inventory_private.stock_values where organization_id=new.organization_id and branch_id=new.branch_id and product_id=new.product_id for update;
 if not found then
  if previous_quantity<>0 then raise exception 'Stock valuation requires reconciliation before posting.' using errcode='23514';end if;
  previous_value:=0;is_estimated:=false;
 end if;
 if previous_quantity=0 and previous_value<>0 then raise exception 'Zero-stock valuation requires reconciliation.' using errcode='23514';end if;
 if new.quantity<0 then
  if previous_quantity<=0 then raise exception 'Insufficient stock for valuation.' using errcode='23514';end if;
  change_value:=-case when -new.quantity=previous_quantity then previous_value else round(previous_value*(-new.quantity)::numeric/previous_quantity,0) end;
  basis:='weighted_average_out';
 else
  if new.kind='transfer' then
   select exists(select 1 from public.inventory_transfer_events e join public.inventory_transfers t on t.organization_id=e.organization_id and t.id=e.transfer_id where e.id=new.document_id and e.organization_id=new.organization_id and e.action='receive' and t.destination_branch_id=new.branch_id) into is_receipt;
   if is_receipt then
    select s.received_value_paisa,c.estimated into change_value,is_estimated
     from public.inventory_transfer_events e join public.inventory_transfer_receipts r on r.organization_id=e.organization_id and r.transfer_id=e.transfer_id and r.product_id=new.product_id
     join inventory_private.transfer_settlements s on s.organization_id=r.organization_id and s.transfer_id=r.transfer_id and s.product_id=r.product_id join inventory_private.transfer_costs c on c.organization_id=r.organization_id and c.transfer_id=r.transfer_id and c.product_id=r.product_id
     where e.id=new.document_id and e.organization_id=new.organization_id and r.received=new.quantity;
    if change_value is null then raise exception 'Transfer receipt cost mismatch.' using errcode='23514';end if;
    if previous_quantity>0 then is_estimated:=is_estimated or (select estimated from inventory_private.stock_values where organization_id=new.organization_id and branch_id=new.branch_id and product_id=new.product_id);end if;
    basis:='transfer_dispatched_cost';
   end if;
  end if;
  if new.kind='return' then
   select exists(select 1 from public.sale_returns r where r.organization_id=new.organization_id and r.id=new.document_id and r.branch_id=new.branch_id) into is_receipt;
   if is_receipt then
    select c.restock_cost_paisa,c.estimated into change_value,is_estimated from public.sale_return_lines r join inventory_private.return_costs c on c.organization_id=r.organization_id and c.return_id=r.return_id and c.sale_line_id=r.sale_line_id where r.organization_id=new.organization_id and r.return_id=new.document_id and r.product_id=new.product_id and r.restock=new.quantity;
    if change_value is null then raise exception 'Linked return cost mismatch.' using errcode='23514';end if;
    if previous_quantity>0 then is_estimated:=is_estimated or(select estimated from inventory_private.stock_values where organization_id=new.organization_id and branch_id=new.branch_id and product_id=new.product_id);end if;
    basis:='return_original_cost';
   end if;
  end if;
  if new.kind='receipt' then
   select exists(select 1 from public.stock_documents d join public.purchase_receipts r on r.id=d.source_id and r.organization_id=d.organization_id and r.branch_id=d.branch_id where d.id=new.document_id and d.organization_id=new.organization_id) into is_receipt;
   if is_receipt then
    select c.unit_cost_paisa into cost from public.stock_documents d join public.purchase_receipt_lines l on l.organization_id=d.organization_id and l.receipt_id=d.source_id and l.product_id=new.product_id and l.quantity=new.quantity join inventory_private.receipt_costs c on c.organization_id=l.organization_id and c.receipt_id=l.receipt_id and c.product_id=l.product_id where d.organization_id=new.organization_id and d.id=new.document_id;
    if cost is null then raise exception 'Receipt cost does not match its stock movement.' using errcode='23514';end if;
    change_value:=new.quantity::numeric*cost;basis:='receipt_actual';
    is_estimated:=is_estimated and previous_quantity>0;
   end if;
  end if;
  if not is_receipt then
   if previous_quantity>0 then change_value:=round(previous_value*new.quantity::numeric/previous_quantity,0);basis:='estimated_average_in';
   else select cost_paisa into cost from public.product_costs where organization_id=new.organization_id and product_id=new.product_id;change_value:=new.quantity::numeric*coalesce(cost,0);basis:='catalog_estimate_in';end if;
   is_estimated:=true;
  end if;
 end if;
 after_value:=previous_value+change_value;
 if new.balance_after=0 then after_value:=0;is_estimated:=false;end if;
 insert into inventory_private.stock_values(organization_id,branch_id,product_id,value_paisa,estimated,updated_at) values(new.organization_id,new.branch_id,new.product_id,after_value,is_estimated,new.created_at)
 on conflict(organization_id,branch_id,product_id) do update set value_paisa=excluded.value_paisa,estimated=excluded.estimated,updated_at=excluded.updated_at;
 insert into inventory_private.valuation_events(movement_id,organization_id,branch_id,product_id,quantity_after,value_delta_paisa,value_after_paisa,basis,estimated,created_at) values(new.id,new.organization_id,new.branch_id,new.product_id,new.balance_after,change_value,after_value,basis,is_estimated,new.created_at);
 return new;
end$$;
alter function public.checkout_receipt(uuid,uuid) set schema inventory_private;
alter function inventory_private.checkout_receipt(uuid,uuid) rename to base_checkout_receipt;
create function public.checkout_receipt(org uuid,sale uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$begin
 return inventory_private.base_checkout_receipt(org,sale)||jsonb_build_object('account',public.sale_account(org,sale));
end$$;
create function public.pos_invoice_activity(org uuid,sale uuid,page_number integer default 1) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare s public.sales%rowtype;items jsonb;returns jsonb;payments jsonb;begin
 select * into s from public.sales where organization_id=org and id=sale;
 if s.id is null or not public.can_checkout(org,s.branch_id) then raise exception 'Invoice unavailable.' using errcode='42501';end if;
 if page_number is null or page_number not between 1 and 100000 then raise exception 'Invalid history page.' using errcode='22023';end if;
 select jsonb_agg(jsonb_build_object('saleLineId',l.id,'name',l.product_name,'sku',l.sku_snapshot,'size',l.size_snapshot,'color',l.color_snapshot,'quantity',l.quantity,'returned',r.n,'remaining',l.quantity-r.n,'netPaisa',l.line_total_paisa::text) order by l.product_id,l.id) into items from public.sale_lines l cross join lateral(select coalesce(sum(quantity),0)n from public.sale_return_lines where organization_id=org and sale_line_id=l.id)r where l.organization_id=org and l.sale_id=sale;
 select coalesce(jsonb_agg(jsonb_build_object('id',r.id,'postedAt',r.posted_at,'reason',r.reason,'actorId',r.actor_id,'valuePaisa',r.return_paisa::text,'creditPaisa',r.credit_applied_paisa::text,'refundPaisa',r.refund_paisa::text,'method',r.refund_method,'reference',r.reference,'lines',(select jsonb_agg(jsonb_build_object('saleLineId',l.sale_line_id,'quantity',l.quantity,'restock',l.restock,'damaged',l.damaged,'discarded',l.discarded,'valuePaisa',l.value_paisa::text) order by l.sale_line_id) from public.sale_return_lines l where l.organization_id=org and l.return_id=r.id)) order by r.posted_at desc,r.id),'[]') into returns from(select * from public.sale_returns where organization_id=org and sale_id=sale order by posted_at desc,id limit 20 offset(page_number-1)*20)r;
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'postedAt',posted_at,'amountPaisa',amount_paisa::text,'method',method,'reference',reference,'reason',reason,'actorId',actor_id) order by posted_at desc,id),'[]') into payments from(select * from public.credit_payments where organization_id=org and sale_id=sale order by posted_at desc,id limit 20 offset(page_number-1)*20)p;
 return jsonb_build_object('account',public.sale_account(org,sale),'lines',items,'returns',returns,'payments',payments,'returnTotal',(select count(*) from public.sale_returns where organization_id=org and sale_id=sale),'paymentTotal',(select count(*) from public.credit_payments where organization_id=org and sale_id=sale),'canManage',s.record_source='checkout' and public.can_manage_attendance(org,s.branch_id));
end$$;
create function public.credit_customer_list(org uuid,branch uuid,search_text text default '',page_number integer default 1) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare rows jsonb;total integer;begin
 if not public.can_manage_attendance(org,branch) then raise exception 'Assigned manager or owner required for customer balances.' using errcode='42501';end if;
 if search_text is null or length(search_text)>120 or page_number is null or page_number not between 1 and 100000 then raise exception 'Check customer filters.' using errcode='22023';end if;
 with matched as materialized(select * from public.credit_customers where organization_id=org and branch_id=branch and(search_text='' or strpos(lower(name||' '||reference),lower(btrim(search_text)))>0)),paged as(select * from matched order by name,id limit 20 offset(page_number-1)*20)
 select(select count(*) from matched),coalesce(jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'reference',c.reference,'outstandingPaisa',a.outstanding::text,'invoiceCount',a.n) order by c.name,c.id),'[]') into total,rows from paged c cross join lateral(select count(*)n,coalesce(sum((public.sale_account(org,id)->>'outstandingPaisa')::numeric),0)outstanding from public.sales where organization_id=org and credit_customer_id=c.id)a;
 return jsonb_build_object('rows',rows,'total',total);
end$$;
create function public.credit_customer_detail(org uuid,customer_id uuid,page_number integer default 1) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare c public.credit_customers%rowtype;rows jsonb;balance numeric;begin
 select * into c from public.credit_customers where organization_id=org and id=customer_id;
 if c.id is null or not public.can_manage_attendance(org,c.branch_id) then raise exception 'Customer unavailable.' using errcode='42501';end if;
 if page_number is null or page_number not between 1 and 100000 then raise exception 'Invalid page.' using errcode='22023';end if;
 select coalesce(sum((public.sale_account(org,id)->>'outstandingPaisa')::numeric),0) into balance from public.sales where organization_id=org and credit_customer_id=customer_id;
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'invoice',invoice_number,'postedAt',created_at,'account',public.sale_account(org,id)) order by created_at desc,id),'[]') into rows from(select * from public.sales where organization_id=org and credit_customer_id=customer_id order by created_at desc,id limit 20 offset(page_number-1)*20)s;
 return jsonb_build_object('id',c.id,'name',c.name,'reference',c.reference,'branchId',c.branch_id,'branch',(select name from public.branches where id=c.branch_id),'outstandingPaisa',balance::text,'invoices',rows,'total',(select count(*) from public.sales where organization_id=org and credit_customer_id=customer_id));
end$$;
revoke all on function public.create_credit_customer(uuid,uuid,uuid,text,text,text),public.finalize_credit_checkout(uuid,uuid,uuid,jsonb,bigint,text,uuid,bigint,text,text,text),public.sale_account(uuid,uuid),public.quote_sale_return(uuid,uuid,jsonb),public.post_sale_return(uuid,uuid,uuid,jsonb,bigint,bigint,text,text,text),public.collect_credit_payment(uuid,uuid,uuid,bigint,text,text,text),public.checkout_receipt(uuid,uuid),public.pos_invoice_activity(uuid,uuid,integer),public.credit_customer_list(uuid,uuid,text,integer),public.credit_customer_detail(uuid,uuid,integer) from public,anon;
grant execute on function public.create_credit_customer(uuid,uuid,uuid,text,text,text),public.finalize_credit_checkout(uuid,uuid,uuid,jsonb,bigint,text,uuid,bigint,text,text,text),public.sale_account(uuid,uuid),public.quote_sale_return(uuid,uuid,jsonb),public.post_sale_return(uuid,uuid,uuid,jsonb,bigint,bigint,text,text,text),public.collect_credit_payment(uuid,uuid,uuid,bigint,text,text,text),public.checkout_receipt(uuid,uuid),public.pos_invoice_activity(uuid,uuid,integer),public.credit_customer_list(uuid,uuid,text,integer),public.credit_customer_detail(uuid,uuid,integer) to authenticated;
revoke all on all functions in schema inventory_private from public,anon,authenticated;
revoke all on all tables in schema inventory_private from public,anon,authenticated;
commit;
