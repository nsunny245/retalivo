-- INV-04: immutable transfer workflow and exact dispatched-cost conservation.
begin;
create table public.inventory_transfers(
 id uuid primary key,organization_id uuid not null references public.organizations(id),source_branch_id uuid not null,destination_branch_id uuid not null,
 source_name text not null,destination_name text not null,created_by uuid not null references auth.users(id),created_at timestamptz not null default clock_timestamp(),reason text not null,
 check(source_branch_id<>destination_branch_id),unique(organization_id,id),
 foreign key(organization_id,source_branch_id) references public.branches(organization_id,id),foreign key(organization_id,destination_branch_id) references public.branches(organization_id,id)
);
create index transfer_history on public.inventory_transfers(organization_id,created_at desc,id);
create table public.inventory_transfer_lines(
 organization_id uuid not null,transfer_id uuid not null,product_id uuid not null,quantity integer not null check(quantity between 1 and 1000000),
 product_name text not null,sku_snapshot text,size_snapshot text not null,color_snapshot text not null,
 primary key(organization_id,transfer_id,product_id),foreign key(organization_id,transfer_id) references public.inventory_transfers(organization_id,id),foreign key(organization_id,product_id) references public.products(organization_id,id)
);
create table public.inventory_transfer_events(
 id uuid primary key,organization_id uuid not null,transfer_id uuid not null,action text not null check(action in ('dispatch','receive','cancel')),
 actor_id uuid not null references auth.users(id),reason text not null check(length(btrim(reason)) between 5 and 300),posted_at timestamptz not null default clock_timestamp(),
 unique(organization_id,transfer_id,action),foreign key(organization_id,transfer_id) references public.inventory_transfers(organization_id,id)
);
-- A transit adjustment records goods that never became destination on-hand stock.
create table public.inventory_transfer_receipts(
 organization_id uuid not null,transfer_id uuid not null,product_id uuid not null,received integer not null check(received>=0),damaged integer not null check(damaged>=0),missing integer not null check(missing>=0),
 primary key(organization_id,transfer_id,product_id),foreign key(organization_id,transfer_id,product_id) references public.inventory_transfer_lines(organization_id,transfer_id,product_id)
);
create table inventory_private.transfer_intents(id uuid primary key,payload jsonb not null,actor_id uuid not null);
create table inventory_private.transfer_costs(
 organization_id uuid not null,transfer_id uuid not null,product_id uuid not null,value_paisa numeric(30,0) not null check(value_paisa>=0),estimated boolean not null,
 primary key(organization_id,transfer_id,product_id),foreign key(organization_id,transfer_id,product_id) references public.inventory_transfer_lines(organization_id,transfer_id,product_id)
);
create table inventory_private.transfer_settlements(
 organization_id uuid not null,transfer_id uuid not null,product_id uuid not null,received_value_paisa numeric(30,0) not null check(received_value_paisa>=0),loss_value_paisa numeric(30,0) not null check(loss_value_paisa>=0),
 primary key(organization_id,transfer_id,product_id),foreign key(organization_id,transfer_id,product_id) references inventory_private.transfer_costs(organization_id,transfer_id,product_id)
);
alter table inventory_private.transfer_intents enable row level security;
alter table inventory_private.transfer_costs enable row level security;
alter table inventory_private.transfer_settlements enable row level security;
create function public.can_read_transfer(org uuid,transfer uuid) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.inventory_transfers t where t.organization_id=org and t.id=transfer and (public.can_read_stock(org,t.source_branch_id) or public.can_read_stock(org,t.destination_branch_id)))
$$;
alter table public.inventory_transfers enable row level security;
revoke all on public.inventory_transfers from anon,authenticated;grant select on public.inventory_transfers to authenticated;
create policy transfer_read on public.inventory_transfers for select to authenticated using(public.can_read_transfer(organization_id,id));
alter table public.inventory_transfer_lines enable row level security;
revoke all on public.inventory_transfer_lines from anon,authenticated;grant select on public.inventory_transfer_lines to authenticated;
create policy transfer_read on public.inventory_transfer_lines for select to authenticated using(public.can_read_transfer(organization_id,transfer_id));
alter table public.inventory_transfer_events enable row level security;
revoke all on public.inventory_transfer_events from anon,authenticated;grant select on public.inventory_transfer_events to authenticated;
create policy transfer_read on public.inventory_transfer_events for select to authenticated using(public.can_read_transfer(organization_id,transfer_id));
alter table public.inventory_transfer_receipts enable row level security;
revoke all on public.inventory_transfer_receipts from anon,authenticated;grant select on public.inventory_transfer_receipts to authenticated;
create policy transfer_read on public.inventory_transfer_receipts for select to authenticated using(public.can_read_transfer(organization_id,transfer_id));
create trigger transfer_immutable before update or delete on public.inventory_transfers for each row execute function inventory_private.immutable();
create trigger transfer_immutable before update or delete on public.inventory_transfer_lines for each row execute function inventory_private.immutable();
create trigger transfer_immutable before update or delete on public.inventory_transfer_events for each row execute function inventory_private.immutable();
create trigger transfer_immutable before update or delete on public.inventory_transfer_receipts for each row execute function inventory_private.immutable();
create trigger transfer_immutable before update or delete on inventory_private.transfer_intents for each row execute function inventory_private.immutable();
create trigger transfer_immutable before update or delete on inventory_private.transfer_costs for each row execute function inventory_private.immutable();
create trigger transfer_immutable before update or delete on inventory_private.transfer_settlements for each row execute function inventory_private.immutable();
revoke all on all tables in schema inventory_private from public,anon,authenticated;

create function public.create_inventory_transfer(org uuid,transfer uuid,source_branch uuid,destination_branch uuid,lines jsonb,post_reason text) returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare item jsonb;normalized jsonb:='[]';intent_payload jsonb;variant uuid;qty integer;p public.products%rowtype;begin
 perform 1 from public.organizations where id=org for update;
 if not public.can_read_stock(org,source_branch) then raise exception 'Source manager or owner permission required.' using errcode='42501';end if;
 if transfer is null or source_branch is null or destination_branch is null or source_branch=destination_branch or post_reason is null or length(btrim(post_reason)) not between 5 and 300 or jsonb_typeof(lines) is distinct from 'array' then raise exception 'Choose different branches, items and a transfer reason.' using errcode='22023';end if;
 if jsonb_array_length(lines) not between 1 and 25 then raise exception 'Choose 1–25 distinct variants.' using errcode='22023';end if;
 for item in select value from jsonb_array_elements(lines) loop
  if jsonb_typeof(item) is distinct from 'object' or exists(select 1 from jsonb_object_keys(item) k where k not in ('variantId','quantity')) then raise exception 'Invalid transfer item fields.' using errcode='22023';end if;
  begin
   variant:=(item->>'variantId')::uuid;
   if item->>'quantity' is null or item->>'quantity' !~ '^[0-9]+$' then raise exception 'Invalid quantity';end if;
   qty:=(item->>'quantity')::integer;
  exception when others then raise exception 'Use valid variants and whole quantities.' using errcode='22023';end;
  if variant is null or qty not between 1 and 1000000 or exists(select 1 from jsonb_array_elements(normalized)x where x->>'variantId'=variant::text) then raise exception 'Check quantities and choose each variant once.' using errcode='22023';end if;
  normalized:=normalized||jsonb_build_array(jsonb_build_object('variantId',variant,'quantity',qty));
 end loop;
 select jsonb_agg(value order by value->>'variantId') into normalized from jsonb_array_elements(normalized);
 intent_payload:=jsonb_build_object('org',org,'source',source_branch,'destination',destination_branch,'lines',normalized,'reason',btrim(post_reason));
 if exists(select 1 from inventory_private.transfer_intents where id=transfer) then
  if exists(select 1 from inventory_private.transfer_intents where id=transfer and payload=intent_payload and actor_id=auth.uid()) then return jsonb_build_object('id',transfer,'replayed',true);end if;
  raise exception 'Transfer reference already used with different details.' using errcode='23514';
 end if;
 perform public.lock_staff_subscription(org);
 if (select count(*) from public.branches where organization_id=org and id in(source_branch,destination_branch) and archived_at is null)<>2 then raise exception 'Choose active branches in this organization.' using errcode='42501';end if;
 if (select count(*) from public.inventory_transfers where organization_id=org and created_by=auth.uid() and created_at>clock_timestamp()-interval '1 minute')>=30 then raise exception 'Too many transfers. Wait a minute.' using errcode='22023';end if;
 insert into public.inventory_transfers(id,organization_id,source_branch_id,destination_branch_id,source_name,destination_name,created_by,reason)
 select transfer,org,source_branch,destination_branch,a.name,b.name,auth.uid(),btrim(post_reason) from public.branches a,public.branches b where a.id=source_branch and b.id=destination_branch;
 for item in select value from jsonb_array_elements(normalized) loop
  select * into p from public.products where organization_id=org and id=(item->>'variantId')::uuid and active and exists(select 1 from public.product_styles s where s.id=products.style_id and s.organization_id=org and s.active);
  if p.id is null then raise exception 'Choose active variants in this organization.' using errcode='23514';end if;
  insert into public.inventory_transfer_lines values(org,transfer,p.id,(item->>'quantity')::integer,p.name,p.sku,p.size,p.color);
 end loop;
 insert into inventory_private.transfer_intents values(transfer,intent_payload,auth.uid());
 insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(org,auth.uid(),'inventory.transfer_created',transfer,btrim(post_reason));
 return jsonb_build_object('id',transfer,'replayed',false);
end$$;

create function public.act_inventory_transfer(org uuid,transfer uuid,request_id uuid,operation text,lines jsonb,post_reason text) returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare t public.inventory_transfers%rowtype;item jsonb;saved_line public.inventory_transfer_lines%rowtype;variant uuid;good integer;bad integer;lost integer;normalized jsonb:='[]';stock_lines jsonb:='[]';intent_payload jsonb;value_good numeric;has_loss boolean:=false;begin
 perform 1 from public.organizations where id=org for update;
 select * into t from public.inventory_transfers where organization_id=org and id=transfer;
 if t.id is null or operation is null or operation not in ('dispatch','receive','cancel') then raise exception 'Transfer unavailable or invalid action.' using errcode='42501';end if;
 if not public.can_read_stock(org,case when operation='receive' then t.destination_branch_id else t.source_branch_id end) then raise exception 'Assigned branch manager or owner permission required.' using errcode='42501';end if;
 if request_id is null or post_reason is null or length(btrim(post_reason)) not between 5 and 300 or jsonb_typeof(lines) is distinct from 'array' then raise exception 'Check action reference, items and reason.' using errcode='22023';end if;
 if operation<>'receive' and lines<>'[]'::jsonb then raise exception 'Dispatch and cancellation use the saved transfer items.' using errcode='22023';end if;
 if operation='receive' then
  if jsonb_array_length(lines)<>(select count(*) from public.inventory_transfer_lines where organization_id=org and transfer_id=transfer) then raise exception 'Account for every dispatched item once.' using errcode='22023';end if;
  for item in select value from jsonb_array_elements(lines) loop
   if jsonb_typeof(item) is distinct from 'object' or exists(select 1 from jsonb_object_keys(item)k where k not in ('variantId','received','damaged','missing')) then raise exception 'Invalid receipt item fields.' using errcode='22023';end if;
   begin
    variant:=(item->>'variantId')::uuid;
    if item->>'received' is null or item->>'received' !~ '^[0-9]+$' or item->>'damaged' is null or item->>'damaged' !~ '^[0-9]+$' or item->>'missing' is null or item->>'missing' !~ '^[0-9]+$' then raise exception 'Invalid counts';end if;
    good:=(item->>'received')::integer;bad:=(item->>'damaged')::integer;lost:=(item->>'missing')::integer;
   exception when others then raise exception 'Use whole received, damaged and missing quantities.' using errcode='22023';end;
   select * into saved_line from public.inventory_transfer_lines where organization_id=org and transfer_id=transfer and product_id=variant;
   if saved_line.product_id is null or good<0 or bad<0 or lost<0 or good::bigint+bad+lost<>saved_line.quantity or exists(select 1 from jsonb_array_elements(normalized)x where x->>'variantId'=variant::text) then raise exception 'Received + damaged + missing must equal each dispatched quantity.' using errcode='22023';end if;
   normalized:=normalized||jsonb_build_array(jsonb_build_object('variantId',variant,'received',good,'damaged',bad,'missing',lost));
   has_loss:=has_loss or bad+lost>0;
  end loop;
  select jsonb_agg(value order by value->>'variantId') into normalized from jsonb_array_elements(normalized);
 end if;
 intent_payload:=jsonb_build_object('org',org,'transfer',transfer,'operation',operation,'lines',normalized,'reason',btrim(post_reason));
 if exists(select 1 from inventory_private.transfer_intents where id=request_id) then
  if exists(select 1 from inventory_private.transfer_intents where id=request_id and payload=intent_payload and actor_id=auth.uid()) then return jsonb_build_object('id',transfer,'replayed',true);end if;
  raise exception 'Action reference already used with different details.' using errcode='23514';
 end if;
 perform public.lock_staff_subscription(org);
 if exists(select 1 from public.inventory_transfer_events where organization_id=org and transfer_id=transfer and action in ('receive','cancel',operation)) then raise exception 'Transfer already processed. Refresh its saved history.' using errcode='23514';end if;
 if operation='receive' and not exists(select 1 from public.inventory_transfer_events where organization_id=org and transfer_id=transfer and action='dispatch') or operation='cancel' and exists(select 1 from public.inventory_transfer_events where organization_id=org and transfer_id=transfer and action='dispatch') then raise exception 'Only dispatched transfers can be received; only drafts can be cancelled.' using errcode='23514';end if;
 if operation='dispatch' and (select count(*) from public.branches where organization_id=org and id in(t.source_branch_id,t.destination_branch_id) and archived_at is null)<>2 or operation='receive' and not exists(select 1 from public.branches where organization_id=org and id=t.destination_branch_id and archived_at is null) then raise exception 'Active destination/source branches are required for this action.' using errcode='42501';end if;
 insert into public.inventory_transfer_events(id,organization_id,transfer_id,action,actor_id,reason) values(request_id,org,transfer,operation,auth.uid(),btrim(post_reason));
 insert into inventory_private.transfer_intents values(request_id,intent_payload,auth.uid());
 if operation='dispatch' then
  select jsonb_agg(jsonb_build_object('variantId',product_id,'quantity',-quantity)) into stock_lines from public.inventory_transfer_lines where organization_id=org and transfer_id=transfer;
  insert into inventory_private.transfer_costs
   select org,transfer,l.product_id,round(v.value_paisa*l.quantity::numeric/nullif(q.quantity,0),0),v.estimated
   from public.inventory_transfer_lines l join inventory_private.stock_values v on v.organization_id=org and v.branch_id=t.source_branch_id and v.product_id=l.product_id
   cross join lateral(select sum(m.quantity) quantity from public.stock_movements m where m.organization_id=org and m.branch_id=t.source_branch_id and m.product_id=l.product_id)q
   where l.organization_id=org and l.transfer_id=transfer and q.quantity>=l.quantity;
  if (select count(*) from inventory_private.transfer_costs where organization_id=org and transfer_id=transfer)<>(select count(*) from public.inventory_transfer_lines where organization_id=org and transfer_id=transfer) then raise exception 'Insufficient source stock or missing valuation.' using errcode='23514';end if;
  perform inventory_private.post_document(org,t.source_branch_id,request_id,'transfer',stock_lines,btrim(post_reason),transfer);
 elsif operation='receive' then
  for item in select value from jsonb_array_elements(normalized) loop
   variant:=(item->>'variantId')::uuid;good:=(item->>'received')::integer;bad:=(item->>'damaged')::integer;lost:=(item->>'missing')::integer;
   insert into public.inventory_transfer_receipts values(org,transfer,variant,good,bad,lost);
   select round(c.value_paisa*good::numeric/l.quantity,0) into value_good from inventory_private.transfer_costs c join public.inventory_transfer_lines l using(organization_id,transfer_id,product_id) where c.organization_id=org and c.transfer_id=transfer and c.product_id=variant;
   if value_good is null then raise exception 'Dispatched cost unavailable; reconcile before receipt.' using errcode='23514';end if;
   insert into inventory_private.transfer_settlements select org,transfer,variant,value_good,value_paisa-value_good from inventory_private.transfer_costs where organization_id=org and transfer_id=transfer and product_id=variant;
   if good>0 then stock_lines:=stock_lines||jsonb_build_array(jsonb_build_object('variantId',variant,'quantity',good));end if;
  end loop;
  if jsonb_array_length(stock_lines)>0 then perform inventory_private.post_document(org,t.destination_branch_id,request_id,'transfer',stock_lines,btrim(post_reason),transfer);end if;
  if has_loss then insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(org,auth.uid(),'inventory.transfer_transit_adjustment',transfer,btrim(post_reason));end if;
 end if;
 insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(org,auth.uid(),'inventory.transfer_'||operation,transfer,btrim(post_reason));
 return jsonb_build_object('id',transfer,'replayed',false);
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

-- Names/IDs only: a source manager can route goods without being granted destination stock access.
create function public.transfer_destinations(org uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$begin
 if not public.is_owner(org) and not exists(select 1 from public.branches where organization_id=org and public.can_read_stock(org,id)) then raise exception 'Transfer permission required.' using errcode='42501';end if;
 return coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',name) order by name,id) from public.branches where organization_id=org and archived_at is null),'[]');
end$$;
create function public.inventory_transfer_detail(org uuid,transfer uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare t public.inventory_transfers%rowtype;items jsonb;events jsonb;state text;begin
 if not public.can_read_transfer(org,transfer) then raise exception 'Transfer unavailable.' using errcode='42501';end if;
 select * into t from public.inventory_transfers where organization_id=org and id=transfer;
 select case when exists(select 1 from public.inventory_transfer_events where organization_id=org and transfer_id=transfer and action='receive') then 'received' when exists(select 1 from public.inventory_transfer_events where organization_id=org and transfer_id=transfer and action='cancel') then 'cancelled' when exists(select 1 from public.inventory_transfer_events where organization_id=org and transfer_id=transfer and action='dispatch') then 'in_transit' else 'draft' end into state;
 select coalesce(jsonb_agg(jsonb_build_object('variantId',l.product_id,'name',l.product_name,'sku',l.sku_snapshot,'size',l.size_snapshot,'color',l.color_snapshot,'quantity',l.quantity,'received',r.received,'damaged',r.damaged,'missing',r.missing)||case when public.is_owner(org) then jsonb_build_object('dispatchedValuePaisa',c.value_paisa::text,'estimated',c.estimated,'receivedValuePaisa',s.received_value_paisa::text,'lossValuePaisa',s.loss_value_paisa::text) else '{}'::jsonb end order by l.product_name,l.product_id),'[]') into items
 from public.inventory_transfer_lines l left join public.inventory_transfer_receipts r using(organization_id,transfer_id,product_id) left join inventory_private.transfer_costs c using(organization_id,transfer_id,product_id) left join inventory_private.transfer_settlements s using(organization_id,transfer_id,product_id) where l.organization_id=org and l.transfer_id=transfer;
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'action',action,'actorId',actor_id,'reason',reason,'postedAt',posted_at) order by posted_at,id),'[]') into events from public.inventory_transfer_events where organization_id=org and transfer_id=transfer;
 return jsonb_build_object('id',transfer,'sourceId',t.source_branch_id,'destinationId',t.destination_branch_id,'source',t.source_name,'destination',t.destination_name,'createdAt',t.created_at,'createdBy',t.created_by,'reason',t.reason,'state',state,'lines',items,'events',events,'canDispatch',state='draft' and public.can_read_stock(org,t.source_branch_id),'canReceive',state='in_transit' and public.can_read_stock(org,t.destination_branch_id));
end$$;
create function public.list_inventory_transfers(org uuid,branch uuid,search_text text default '',state_filter text default '',page_number integer default 1) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare rows jsonb;total integer;begin
 if not public.can_read_stock(org,branch) then raise exception 'Assigned branch manager or owner permission required.' using errcode='42501';end if;
 if search_text is null or length(search_text)>120 or state_filter is null or state_filter not in ('','draft','in_transit','received','cancelled') or page_number is null or page_number not between 1 and 100000 then raise exception 'Check transfer filters.' using errcode='22023';end if;
 with scoped as materialized(select t.*,case when exists(select 1 from public.inventory_transfer_events where transfer_id=t.id and action='receive') then 'received' when exists(select 1 from public.inventory_transfer_events where transfer_id=t.id and action='cancel') then 'cancelled' when exists(select 1 from public.inventory_transfer_events where transfer_id=t.id and action='dispatch') then 'in_transit' else 'draft' end state from public.inventory_transfers t where t.organization_id=org and branch in(t.source_branch_id,t.destination_branch_id) and (search_text='' or strpos(lower(t.id::text||' '||t.source_name||' '||t.destination_name||' '||t.reason),lower(btrim(search_text)))>0)),matched as materialized(select * from scoped where state_filter='' or state=state_filter),paged as(select * from matched order by created_at desc,id desc limit 20 offset (page_number-1)*20)
 select (select count(*) from matched),coalesce(jsonb_agg(jsonb_build_object('id',p.id,'source',p.source_name,'destination',p.destination_name,'createdAt',p.created_at,'reason',p.reason,'state',p.state,'units',x.units,'transitUnits',case when p.state='in_transit' then x.units else 0 end) order by p.created_at desc,p.id desc),'[]') into total,rows from paged p cross join lateral(select sum(quantity) units from public.inventory_transfer_lines where organization_id=org and transfer_id=p.id)x;
 return jsonb_build_object('rows',rows,'total',total);
end$$;
revoke all on function public.can_read_transfer(uuid,uuid),public.create_inventory_transfer(uuid,uuid,uuid,uuid,jsonb,text),public.act_inventory_transfer(uuid,uuid,uuid,text,jsonb,text),public.transfer_destinations(uuid),public.inventory_transfer_detail(uuid,uuid),public.list_inventory_transfers(uuid,uuid,text,text,integer) from public,anon;
grant execute on function public.can_read_transfer(uuid,uuid),public.create_inventory_transfer(uuid,uuid,uuid,uuid,jsonb,text),public.act_inventory_transfer(uuid,uuid,uuid,text,jsonb,text),public.transfer_destinations(uuid),public.inventory_transfer_detail(uuid,uuid),public.list_inventory_transfers(uuid,uuid,text,text,integer) to authenticated;
revoke all on all functions in schema inventory_private from public,anon,authenticated;
create function public.can_operate_transfers(org uuid,branch uuid) returns boolean language sql stable security definer set search_path='' as $$
 select public.can_read_stock(org,branch) and exists(select 1 from public.organizations o join public.subscriptions s on s.organization_id=o.id join public.branches b on b.organization_id=o.id where o.id=org and b.id=branch and b.archived_at is null and o.status='active' and s.state in ('trial','active','grace') and s.expires_at>now())
$$;
revoke all on function public.can_operate_transfers(uuid,uuid) from public,anon;grant execute on function public.can_operate_transfers(uuid,uuid) to authenticated;
commit;
