-- INV-03: immutable receiving, protected costs and atomic branch valuation.
begin;
-- Freeze inserts through the valuation cutover so no in-flight movement is missed.
lock table public.organizations, public.stock_movements in exclusive mode nowait;
create table public.purchase_receipts(
 id uuid primary key,organization_id uuid not null references public.organizations(id),branch_id uuid not null,
 supplier_name text not null check(length(btrim(supplier_name)) between 2 and 120),supplier_reference text not null default '' check(length(supplier_reference)<=80),
 reason text not null check(length(btrim(reason)) between 5 and 300),actor_id uuid not null references auth.users(id),branch_name text not null,posted_at timestamptz not null,
 unique(organization_id,id),foreign key(organization_id,branch_id) references public.branches(organization_id,id)
);
create unique index receipt_supplier_reference on public.purchase_receipts(organization_id,lower(btrim(supplier_name)),lower(btrim(supplier_reference))) where supplier_reference<>'';
create index receipt_branch_history on public.purchase_receipts(organization_id,branch_id,posted_at desc,id);
create table public.purchase_receipt_lines(
 organization_id uuid not null,receipt_id uuid not null,product_id uuid not null,quantity integer not null check(quantity between 1 and 1000000),
 product_name text not null,sku_snapshot text,size_snapshot text not null,color_snapshot text not null,
 primary key(organization_id,receipt_id,product_id),foreign key(organization_id,receipt_id) references public.purchase_receipts(organization_id,id),foreign key(organization_id,product_id) references public.products(organization_id,id)
);
create table inventory_private.receipt_intents(receipt_id uuid primary key references public.purchase_receipts(id),payload jsonb not null);
create table inventory_private.receipt_costs(
 organization_id uuid not null,receipt_id uuid not null,product_id uuid not null,unit_cost_paisa bigint not null check(unit_cost_paisa between 0 and 99999999999),
 primary key(organization_id,receipt_id,product_id),foreign key(organization_id,receipt_id,product_id) references public.purchase_receipt_lines(organization_id,receipt_id,product_id)
);
create table inventory_private.stock_values(
 organization_id uuid not null,branch_id uuid not null,product_id uuid not null,value_paisa numeric(30,0) not null check(value_paisa>=0),estimated boolean not null,updated_at timestamptz not null default clock_timestamp(),
 primary key(organization_id,branch_id,product_id),foreign key(organization_id,branch_id) references public.branches(organization_id,id),foreign key(organization_id,product_id) references public.products(organization_id,id)
);
create table inventory_private.valuation_cutover(
 organization_id uuid not null,branch_id uuid not null,product_id uuid not null,quantity bigint not null,value_paisa numeric(30,0) not null,recorded_at timestamptz not null default clock_timestamp(),
 primary key(organization_id,branch_id,product_id)
);
create table inventory_private.valuation_events(
 movement_id uuid primary key references public.stock_movements(id),organization_id uuid not null,branch_id uuid not null,product_id uuid not null,
 quantity_after bigint not null,value_delta_paisa numeric(30,0) not null,value_after_paisa numeric(30,0) not null check(value_after_paisa>=0),basis text not null,estimated boolean not null,created_at timestamptz not null
);
alter table inventory_private.receipt_intents enable row level security;
alter table inventory_private.receipt_costs enable row level security;
alter table inventory_private.stock_values enable row level security;
alter table inventory_private.valuation_cutover enable row level security;
alter table inventory_private.valuation_events enable row level security;
-- Preserve existing quantities. Existing cost history is unknown, so cutover is an explicit estimate.
insert into inventory_private.valuation_cutover(organization_id,branch_id,product_id,quantity,value_paisa)
 select m.organization_id,m.branch_id,m.product_id,sum(m.quantity),sum(m.quantity)::numeric*coalesce(c.cost_paisa,0) from public.stock_movements m left join public.product_costs c on c.organization_id=m.organization_id and c.product_id=m.product_id group by m.organization_id,m.branch_id,m.product_id,c.cost_paisa;
do $$begin if exists(select 1 from inventory_private.valuation_cutover where quantity<0) then raise exception 'Resolve negative legacy stock before initializing valuation.' using errcode='23514';end if;end$$;
insert into inventory_private.stock_values(organization_id,branch_id,product_id,value_paisa,estimated) select organization_id,branch_id,product_id,value_paisa,quantity>0 from inventory_private.valuation_cutover;

alter table public.purchase_receipts enable row level security;alter table public.purchase_receipt_lines enable row level security;
revoke all on public.purchase_receipts,public.purchase_receipt_lines from anon,authenticated;
grant select on public.purchase_receipts,public.purchase_receipt_lines to authenticated;
create policy receipt_read on public.purchase_receipts for select to authenticated using(public.can_read_stock(organization_id,branch_id));
create policy receipt_line_read on public.purchase_receipt_lines for select to authenticated using(exists(select 1 from public.purchase_receipts r where r.organization_id=purchase_receipt_lines.organization_id and r.id=purchase_receipt_lines.receipt_id and public.can_read_stock(r.organization_id,r.branch_id)));
revoke all on all tables in schema inventory_private from public,anon,authenticated;
create trigger purchase_receipt_immutable before update or delete on public.purchase_receipts for each row execute function inventory_private.immutable();
create trigger purchase_line_immutable before update or delete on public.purchase_receipt_lines for each row execute function inventory_private.immutable();
create trigger receipt_cost_immutable before update or delete on inventory_private.receipt_costs for each row execute function inventory_private.immutable();
create trigger receipt_intent_immutable before update or delete on inventory_private.receipt_intents for each row execute function inventory_private.immutable();
create trigger valuation_cutover_immutable before update or delete on inventory_private.valuation_cutover for each row execute function inventory_private.immutable();
create trigger valuation_event_immutable before update or delete on inventory_private.valuation_events for each row execute function inventory_private.immutable();

-- The stock INSERT guard already holds/updates the organization serialization row.
-- This AFTER trigger makes every stock change and carrying-value change one transaction.
create function inventory_private.value_movement() returns trigger language plpgsql security definer set search_path='' as $$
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
create trigger stock_valuation_post after insert on public.stock_movements for each row execute function inventory_private.value_movement();

create function public.post_purchase_receipt(org uuid,branch uuid,receipt uuid,supplier text,supplier_ref text,lines jsonb,post_reason text) returns jsonb
language plpgsql volatile security definer set search_path='' as $$
declare item jsonb;normalized jsonb:='[]';stock_lines jsonb:='[]';variant uuid;qty integer;cost bigint;p public.products%rowtype;receipt_payload jsonb;old public.purchase_receipts%rowtype;stock_result jsonb;stamp timestamptz;begin
 perform 1 from public.organizations where id=org for update;
 if not public.is_owner(org) then raise exception 'Owner permission required to receive stock and costs.' using errcode='42501';end if;
 if receipt is null or supplier is null or length(btrim(supplier)) not between 2 and 120 or supplier_ref is null or length(btrim(supplier_ref))>80 or post_reason is null or length(btrim(post_reason)) not between 5 and 300 or jsonb_typeof(lines) is distinct from 'array' then raise exception 'Check supplier details, receipt items and posting reason.' using errcode='22023';end if;
 if jsonb_array_length(lines) not between 1 and 25 then raise exception 'Choose 1–25 distinct variants.' using errcode='22023';end if;
 for item in select value from jsonb_array_elements(lines) loop
  if jsonb_typeof(item) is distinct from 'object' or exists(select 1 from jsonb_object_keys(item) k where k not in ('variantId','quantity','unitCostPaisa')) then raise exception 'Invalid receipt line fields.' using errcode='22023';end if;
  begin
   variant:=(item->>'variantId')::uuid;
   if item->>'quantity' is null or item->>'quantity' !~ '^[0-9]+$' or item->>'unitCostPaisa' is null or item->>'unitCostPaisa' !~ '^[0-9]+$' then raise exception 'Invalid quantity or cost';end if;
   qty:=(item->>'quantity')::integer;cost:=(item->>'unitCostPaisa')::bigint;
  exception when others then raise exception 'Use valid variants, whole quantities and integer paisa costs.' using errcode='22023';end;
  if variant is null or qty not between 1 and 1000000 or cost not between 0 and 99999999999 then raise exception 'Check receipt quantity and unit cost limits.' using errcode='22023';end if;
  if exists(select 1 from jsonb_array_elements(normalized)x where x->>'variantId'=variant::text) then raise exception 'Each variant may occur only once in a receipt.' using errcode='22023';end if;
  normalized:=normalized||jsonb_build_array(jsonb_build_object('variantId',variant,'quantity',qty,'unitCostPaisa',cost));
 end loop;
 select jsonb_agg(value order by value->>'variantId') into normalized from jsonb_array_elements(normalized);
 receipt_payload:=jsonb_build_object('branch',branch,'supplier',btrim(supplier),'reference',btrim(supplier_ref),'lines',normalized,'reason',btrim(post_reason));
 select * into old from public.purchase_receipts where id=receipt;
 if old.id is not null then
  if old.organization_id=org and old.actor_id=auth.uid() and exists(select 1 from inventory_private.receipt_intents where receipt_id=receipt and receipt_intents.payload=receipt_payload) then return jsonb_build_object('id',receipt,'postedAt',old.posted_at,'replayed',true);end if;
  raise exception 'This receipt reference has already been used with different details.' using errcode='23514';
 end if;
 perform public.lock_staff_subscription(org);
 if not exists(select 1 from public.branches where organization_id=org and id=branch and archived_at is null) then raise exception 'Choose an active branch in this organization.' using errcode='42501';end if;
 if btrim(supplier_ref)<>'' and exists(select 1 from public.purchase_receipts where organization_id=org and lower(btrim(supplier_name))=lower(btrim(supplier)) and lower(btrim(supplier_reference))=lower(btrim(supplier_ref))) then raise exception 'This supplier reference has already been received in this organization.' using errcode='23505';end if;
 if (select count(*) from public.purchase_receipts where organization_id=org and actor_id=auth.uid() and posted_at>clock_timestamp()-interval '1 minute')>=30 then raise exception 'Too many receipts. Wait a minute before posting again.' using errcode='22023';end if;
 stamp:=clock_timestamp();
 insert into public.purchase_receipts(id,organization_id,branch_id,supplier_name,supplier_reference,reason,actor_id,branch_name,posted_at) select receipt,org,branch,btrim(supplier),btrim(supplier_ref),btrim(post_reason),auth.uid(),b.name,stamp from public.branches b where b.organization_id=org and b.id=branch;
 for item in select value from jsonb_array_elements(normalized) loop
  variant:=(item->>'variantId')::uuid;qty:=(item->>'quantity')::integer;cost:=(item->>'unitCostPaisa')::bigint;
  select * into p from public.products where organization_id=org and id=variant;
  if p.id is null then raise exception 'Variant unavailable in this organization.' using errcode='42501';end if;
  insert into public.purchase_receipt_lines(organization_id,receipt_id,product_id,quantity,product_name,sku_snapshot,size_snapshot,color_snapshot) values(org,receipt,variant,qty,p.name,p.sku,p.size,p.color);
  insert into inventory_private.receipt_costs(organization_id,receipt_id,product_id,unit_cost_paisa) values(org,receipt,variant,cost);
  stock_lines:=stock_lines||jsonb_build_array(jsonb_build_object('variantId',variant,'quantity',qty));
 end loop;
 insert into inventory_private.receipt_intents(receipt_id,payload) values(receipt,receipt_payload);
 stock_result:=inventory_private.post_document(org,branch,receipt,'receipt',stock_lines,btrim(post_reason),receipt);
 return jsonb_build_object('id',receipt,'postedAt',stamp,'replayed',false);
end$$;
create function public.receiving_variants(org uuid,branch uuid,search_text text default '',page_number integer default 1) returns jsonb language plpgsql stable security definer set search_path='' as $$begin
 if not public.is_owner(org) then raise exception 'Owner permission required.' using errcode='42501';end if;
 return public.stock_overview(org,branch,search_text,page_number);
end$$;
create function public.list_purchase_receipts(org uuid,branch uuid,search_text text default '',page_number integer default 1) returns jsonb
language plpgsql stable security definer set search_path='' as $$declare rows jsonb;total integer;begin
 if not public.can_read_stock(org,branch) then raise exception 'Receiving branch permission required.' using errcode='42501';end if;
 if search_text is null or length(search_text)>120 or page_number is null or page_number not between 1 and 100000 then raise exception 'Check receiving filters.' using errcode='22023';end if;
 with matched as materialized(select r.* from public.purchase_receipts r where r.organization_id=org and r.branch_id=branch and (search_text='' or strpos(lower(r.supplier_name||' '||r.supplier_reference||' '||r.id::text),lower(btrim(search_text)))>0)),paged as(select * from matched order by posted_at desc,id desc limit 20 offset (page_number-1)*20)
 select (select count(*) from matched),coalesce(jsonb_agg(jsonb_build_object('id',r.id,'supplier',r.supplier_name,'reference',r.supplier_reference,'reason',r.reason,'postedAt',r.posted_at,'branchName',r.branch_name,'lineCount',x.n,'units',x.units)||case when public.is_owner(org) then jsonb_build_object('totalCostPaisa',x.total::text) else '{}'::jsonb end order by r.posted_at desc,r.id desc),'[]'::jsonb) into total,rows from paged r cross join lateral(select count(*) n,sum(l.quantity) units,sum(l.quantity::numeric*c.unit_cost_paisa) total from public.purchase_receipt_lines l join inventory_private.receipt_costs c on c.organization_id=l.organization_id and c.receipt_id=l.receipt_id and c.product_id=l.product_id where l.organization_id=org and l.receipt_id=r.id)x;
 return jsonb_build_object('rows',rows,'total',total);
end$$;
create function public.purchase_receipt_detail(org uuid,receipt uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$declare r public.purchase_receipts%rowtype;rows jsonb;total numeric;begin
 select * into r from public.purchase_receipts where organization_id=org and id=receipt;
 if r.id is null or not public.can_read_stock(org,r.branch_id) then raise exception 'Receipt unavailable.' using errcode='42501';end if;
 select coalesce(jsonb_agg(jsonb_build_object('variantId',l.product_id,'name',l.product_name,'sku',l.sku_snapshot,'size',l.size_snapshot,'color',l.color_snapshot,'quantity',l.quantity)||case when public.is_owner(org) then jsonb_build_object('unitCostPaisa',c.unit_cost_paisa,'lineTotalPaisa',(l.quantity::numeric*c.unit_cost_paisa)::text,'valueAfterPaisa',e.value_after_paisa::text,'estimatedAfter',e.estimated) else '{}'::jsonb end order by l.product_name,l.product_id),'[]'::jsonb),sum(l.quantity::numeric*c.unit_cost_paisa) into rows,total
 from public.purchase_receipt_lines l join inventory_private.receipt_costs c on c.organization_id=l.organization_id and c.receipt_id=l.receipt_id and c.product_id=l.product_id left join public.stock_movements m on m.organization_id=l.organization_id and m.document_id=l.receipt_id and m.product_id=l.product_id left join inventory_private.valuation_events e on e.movement_id=m.id where l.organization_id=org and l.receipt_id=receipt;
 return jsonb_build_object('id',r.id,'branchId',r.branch_id,'branchName',r.branch_name,'supplier',r.supplier_name,'reference',r.supplier_reference,'reason',r.reason,'actorId',r.actor_id,'postedAt',r.posted_at,'lines',rows)||case when public.is_owner(org) then jsonb_build_object('totalCostPaisa',total::text) else '{}'::jsonb end;
end$$;
create function public.branch_stock_valuation(org uuid,branch uuid,search_text text default '',page_number integer default 1) returns jsonb
language plpgsql stable security definer set search_path='' as $$declare rows jsonb;total integer;begin
 if not public.is_owner(org) or not exists(select 1 from public.branches where organization_id=org and id=branch) then raise exception 'Owner branch permission required for valuation.' using errcode='42501';end if;
 if search_text is null or length(search_text)>120 or page_number is null or page_number not between 1 and 100000 then raise exception 'Check valuation filters.' using errcode='22023';end if;
 with matched as materialized(select p.* from public.products p where p.organization_id=org and (search_text='' or strpos(lower(p.name||' '||coalesce(p.sku,'')||' '||p.size||' '||p.color),lower(btrim(search_text)))>0)),paged as(select * from matched order by name,id limit 24 offset (page_number-1)*24)
 select (select count(*) from matched),coalesce(jsonb_agg(jsonb_build_object('variantId',p.id,'name',p.name,'sku',p.sku,'size',p.size,'color',p.color,'quantity',q.quantity,'valuePaisa',coalesce(v.value_paisa,0)::text,'averageCostPaisa',case when q.quantity>0 then round(coalesce(v.value_paisa,0)/q.quantity,0)::text else null end,'estimated',coalesce(v.estimated,false),'needsReconciliation',q.quantity>0 and v.product_id is null) order by p.name,p.id),'[]'::jsonb) into total,rows
 from paged p cross join lateral(select coalesce(sum(quantity),0) quantity from public.stock_movements where organization_id=org and branch_id=branch and product_id=p.id)q left join inventory_private.stock_values v on v.organization_id=org and v.branch_id=branch and v.product_id=p.id;
 return jsonb_build_object('rows',rows,'total',total,'asOf',statement_timestamp());
end$$;
revoke all on all functions in schema inventory_private from public,anon,authenticated;
revoke all on function public.post_purchase_receipt(uuid,uuid,uuid,text,text,jsonb,text),public.receiving_variants(uuid,uuid,text,integer),public.list_purchase_receipts(uuid,uuid,text,integer),public.purchase_receipt_detail(uuid,uuid),public.branch_stock_valuation(uuid,uuid,text,integer) from public,anon;
grant execute on function public.post_purchase_receipt(uuid,uuid,uuid,text,text,jsonb,text),public.receiving_variants(uuid,uuid,text,integer),public.list_purchase_receipts(uuid,uuid,text,integer),public.purchase_receipt_detail(uuid,uuid),public.branch_stock_valuation(uuid,uuid,text,integer) to authenticated;

commit;
