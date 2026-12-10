-- INV-05: reasoned counts, configurable owner approval and scoped reconciled reports.
begin;
create table public.inventory_count_policy(
 organization_id uuid not null,branch_id uuid not null,requires_approval boolean not null default false,version integer not null default 1,
 primary key(organization_id,branch_id),foreign key(organization_id,branch_id) references public.branches(organization_id,id)
);
create table public.inventory_thresholds(
 organization_id uuid not null,branch_id uuid not null,product_id uuid not null,threshold bigint not null check(threshold between 0 and 999999999999),version integer not null default 1,
 primary key(organization_id,branch_id,product_id),foreign key(organization_id,branch_id) references public.branches(organization_id,id),foreign key(organization_id,product_id) references public.products(organization_id,id)
);
create table public.inventory_counts(
 id uuid primary key,organization_id uuid not null,branch_id uuid not null,branch_name text not null,actor_id uuid not null references auth.users(id),reason text not null check(length(btrim(reason)) between 5 and 300),
 requires_approval boolean not null,created_at timestamptz not null default clock_timestamp(),unique(organization_id,id),foreign key(organization_id,branch_id) references public.branches(organization_id,id)
);
create table public.inventory_count_lines(
 organization_id uuid not null,count_id uuid not null,product_id uuid not null,expected_quantity bigint not null,counted_quantity bigint not null check(counted_quantity between 0 and 999999999999),expected_sequence bigint not null check(expected_sequence>=0),
 product_name text not null,sku_snapshot text,size_snapshot text not null,color_snapshot text not null,
 primary key(organization_id,count_id,product_id),check(abs(counted_quantity-expected_quantity)<=1000000),
 foreign key(organization_id,count_id) references public.inventory_counts(organization_id,id),foreign key(organization_id,product_id) references public.products(organization_id,id)
);
create table public.inventory_count_decisions(
 id uuid primary key,organization_id uuid not null,count_id uuid not null,decision text not null check(decision in ('approve','reject')),actor_id uuid not null references auth.users(id),reason text not null check(length(btrim(reason)) between 5 and 300),posted_at timestamptz not null default clock_timestamp(),
 unique(organization_id,count_id),foreign key(organization_id,count_id) references public.inventory_counts(organization_id,id)
);
create table inventory_private.count_intents(id uuid primary key,payload jsonb not null,actor_id uuid not null);
alter table inventory_private.count_intents enable row level security;
revoke all on inventory_private.count_intents from public,anon,authenticated;
alter table public.inventory_count_policy enable row level security;revoke all on public.inventory_count_policy from anon,authenticated;grant select on public.inventory_count_policy to authenticated;
create policy scoped_read on public.inventory_count_policy for select to authenticated using(public.can_read_stock(organization_id,branch_id));
alter table public.inventory_thresholds enable row level security;revoke all on public.inventory_thresholds from anon,authenticated;grant select on public.inventory_thresholds to authenticated;
create policy scoped_read on public.inventory_thresholds for select to authenticated using(public.can_read_stock(organization_id,branch_id));
alter table public.inventory_counts enable row level security;revoke all on public.inventory_counts from anon,authenticated;grant select on public.inventory_counts to authenticated;
create policy scoped_read on public.inventory_counts for select to authenticated using(public.can_read_stock(organization_id,branch_id));
alter table public.inventory_count_lines enable row level security;revoke all on public.inventory_count_lines from anon,authenticated;grant select on public.inventory_count_lines to authenticated;
create policy scoped_read on public.inventory_count_lines for select to authenticated using(exists(select 1 from public.inventory_counts c where c.organization_id=inventory_count_lines.organization_id and c.id=inventory_count_lines.count_id and public.can_read_stock(c.organization_id,c.branch_id)));
alter table public.inventory_count_decisions enable row level security;revoke all on public.inventory_count_decisions from anon,authenticated;grant select on public.inventory_count_decisions to authenticated;
create policy scoped_read on public.inventory_count_decisions for select to authenticated using(exists(select 1 from public.inventory_counts c where c.organization_id=inventory_count_decisions.organization_id and c.id=inventory_count_decisions.count_id and public.can_read_stock(c.organization_id,c.branch_id)));
create trigger count_immutable before update or delete on public.inventory_counts for each row execute function inventory_private.immutable();
create trigger count_immutable before update or delete on public.inventory_count_lines for each row execute function inventory_private.immutable();
create trigger count_immutable before update or delete on public.inventory_count_decisions for each row execute function inventory_private.immutable();
create trigger count_immutable before update or delete on inventory_private.count_intents for each row execute function inventory_private.immutable();
create function public.save_inventory_setting(org uuid,branch uuid,request_id uuid,variant uuid,threshold bigint,approval boolean,expected_version integer,post_reason text) returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare intent_payload jsonb;current_version integer;begin
 perform 1 from public.organizations where id=org for update;
 if not public.is_owner(org) then raise exception 'Owner permission required for inventory settings.' using errcode='42501';end if;
 if request_id is null or post_reason is null or length(btrim(post_reason)) not between 5 and 300 or expected_version is null or expected_version<0 or (variant is null and (approval is null or threshold is not null)) or (variant is not null and (approval is not null or threshold is null or threshold not between 0 and 999999999999)) then raise exception 'Check threshold, approval setting, version and reason.' using errcode='22023';end if;
 intent_payload:=jsonb_build_object('org',org,'branch',branch,'variant',variant,'threshold',threshold,'approval',approval,'version',expected_version,'reason',btrim(post_reason));
 if exists(select 1 from inventory_private.count_intents where id=request_id) then
  if exists(select 1 from inventory_private.count_intents where id=request_id and payload=intent_payload and actor_id=auth.uid()) then return jsonb_build_object('id',request_id,'replayed',true);end if;
  raise exception 'Reference already used with different details.' using errcode='23514';end if;
 perform public.lock_staff_subscription(org);
 if not exists(select 1 from public.branches where organization_id=org and id=branch and archived_at is null) then raise exception 'Choose an active branch.' using errcode='42501';end if;
 if variant is null then
  select version into current_version from public.inventory_count_policy where organization_id=org and branch_id=branch;
  if coalesce(current_version,0)<>expected_version then raise exception 'Approval policy changed. Refresh first.' using errcode='23514';end if;
  insert into public.inventory_count_policy values(org,branch,approval,1) on conflict(organization_id,branch_id) do update set requires_approval=excluded.requires_approval,version=inventory_count_policy.version+1;
 else
  if not exists(select 1 from public.products where organization_id=org and id=variant) then raise exception 'Variant unavailable.' using errcode='42501';end if;
  select version into current_version from public.inventory_thresholds where organization_id=org and branch_id=branch and product_id=variant;
  if coalesce(current_version,0)<>expected_version then raise exception 'Threshold changed. Refresh first.' using errcode='23514';end if;
  insert into public.inventory_thresholds values(org,branch,variant,threshold,1) on conflict(organization_id,branch_id,product_id) do update set threshold=excluded.threshold,version=inventory_thresholds.version+1;
 end if;
 insert into inventory_private.count_intents values(request_id,intent_payload,auth.uid());
 insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(org,auth.uid(),'inventory.setting_changed',request_id,btrim(post_reason));
 return jsonb_build_object('id',request_id,'replayed',false);
end$$;

create function inventory_private.apply_count(org uuid,count_ref uuid,document uuid,post_reason text) returns void language plpgsql volatile security definer set search_path='' as $$
declare c public.inventory_counts%rowtype;saved_line public.inventory_count_lines%rowtype;qty bigint;seq bigint;stock_lines jsonb:='[]';begin
 select * into c from public.inventory_counts where organization_id=org and id=count_ref;
 -- Reject stale snapshots, even if intervening movements returned to the same balance.
 update public.organizations set inventory_revision=inventory_revision+1 where id=org;
 for saved_line in select * from public.inventory_count_lines where organization_id=org and count_id=count_ref loop
  select coalesce(sum(quantity),0),coalesce(max(ledger_sequence),0) into qty,seq from public.stock_movements where organization_id=org and branch_id=c.branch_id and product_id=saved_line.product_id;
  if qty<>saved_line.expected_quantity or seq<>saved_line.expected_sequence then raise exception 'Stock moved after this count snapshot. Reject this count and take a fresh count.' using errcode='23514';end if;
  if saved_line.counted_quantity<>qty then stock_lines:=stock_lines||jsonb_build_array(jsonb_build_object('variantId',saved_line.product_id,'quantity',saved_line.counted_quantity-qty,'expectedQuantity',qty));end if;
 end loop;
 if jsonb_array_length(stock_lines)>0 then perform inventory_private.post_document(org,c.branch_id,document,'adjustment',stock_lines,post_reason,null);end if;
end$$;

-- Revalidate stock permissions after waiting for any concurrent organization change.
create or replace function inventory_private.post_document(org uuid,branch uuid,document uuid,movement_kind text,lines jsonb,post_reason text,source uuid default null) returns jsonb
language plpgsql volatile security definer set search_path='' as $$
declare item jsonb;normalized jsonb:='[]'::jsonb;payload jsonb;existing public.stock_documents%rowtype;p public.products%rowtype;variant uuid;delta integer;expected bigint;balance bigint;stamp timestamptz:=clock_timestamp();branch_name text;actor uuid:=auth.uid();begin
 perform 1 from public.organizations where id=org for update;
 if actor is null or not public.can_read_catalog(org) or not public.has_branch_access(org,branch) then raise exception 'Stock branch permission required.' using errcode='42501';end if;
 if movement_kind in ('opening','adjustment','return') and not public.is_owner(org) and not (
  movement_kind='adjustment' and exists(select 1 from public.inventory_count_decisions d join public.inventory_counts c on c.organization_id=d.organization_id and c.id=d.count_id where d.id=document and d.organization_id=org and c.branch_id=branch and d.decision='approve' and d.actor_id=actor and not c.requires_approval and public.can_read_stock(org,branch))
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
create function public.submit_inventory_count(org uuid,branch uuid,count_ref uuid,lines jsonb,post_reason text) returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare item jsonb;normalized jsonb:='[]';intent_payload jsonb;v uuid;qty bigint;expected bigint;seq bigint;balance bigint;latest bigint;needs_approval boolean;begin
 perform 1 from public.organizations where id=org for update;
 if not public.can_read_stock(org,branch) then raise exception 'Assigned manager or owner permission required.' using errcode='42501';end if;
 if count_ref is null or post_reason is null or length(btrim(post_reason)) not between 5 and 300 or jsonb_typeof(lines) is distinct from 'array' then raise exception 'Check count items and reason.' using errcode='22023';end if;
 if jsonb_array_length(lines) not between 1 and 25 then raise exception 'Count 1–25 distinct variants per submission.' using errcode='22023';end if;
 for item in select value from jsonb_array_elements(lines) loop
  if jsonb_typeof(item) is distinct from 'object' or exists(select 1 from jsonb_object_keys(item)k where k not in ('variantId','countedQuantity','expectedQuantity','expectedSequence')) then raise exception 'Invalid count fields.' using errcode='22023';end if;
  begin
   v:=(item->>'variantId')::uuid;
   if item->>'countedQuantity' is null or item->>'countedQuantity' !~ '^[0-9]+$' or item->>'expectedQuantity' is null or item->>'expectedQuantity' !~ '^[0-9]+$' or item->>'expectedSequence' is null or item->>'expectedSequence' !~ '^[0-9]+$' then raise exception 'Invalid count';end if;
   qty:=(item->>'countedQuantity')::bigint;expected:=(item->>'expectedQuantity')::bigint;seq:=(item->>'expectedSequence')::bigint;
  exception when others then raise exception 'Use valid variants, whole counts and snapshot references.' using errcode='22023';end;
  if v is null or qty not between 0 and 999999999999 or expected not between 0 and 999999999999 or seq<0 or abs(qty-expected)>1000000 or exists(select 1 from jsonb_array_elements(normalized)x where x->>'variantId'=v::text) then raise exception 'Check count limits and duplicate variants; maximum variance is 1,000,000 units.' using errcode='22023';end if;
  normalized:=normalized||jsonb_build_array(jsonb_build_object('variantId',v,'countedQuantity',qty,'expectedQuantity',expected,'expectedSequence',seq::text));
 end loop;
 select jsonb_agg(value order by value->>'variantId') into normalized from jsonb_array_elements(normalized);
 intent_payload:=jsonb_build_object('org',org,'branch',branch,'lines',normalized,'reason',btrim(post_reason));
 if exists(select 1 from inventory_private.count_intents where id=count_ref) then
  if exists(select 1 from inventory_private.count_intents where id=count_ref and payload=intent_payload and actor_id=auth.uid()) then return jsonb_build_object('id',count_ref,'replayed',true);end if;
  raise exception 'Count reference already used with different details.' using errcode='23514';end if;
 perform public.lock_staff_subscription(org);
 if not exists(select 1 from public.branches where organization_id=org and id=branch and archived_at is null) then raise exception 'Choose an active branch.' using errcode='42501';end if;
 if (select count(*) from public.inventory_counts where organization_id=org and actor_id=auth.uid() and created_at>clock_timestamp()-interval '1 minute')>=30 then raise exception 'Too many counts. Wait a minute.' using errcode='22023';end if;
 select coalesce((select requires_approval from public.inventory_count_policy where organization_id=org and branch_id=branch),false) into needs_approval;
 insert into public.inventory_counts(id,organization_id,branch_id,branch_name,actor_id,reason,requires_approval) select count_ref,org,branch,name,auth.uid(),btrim(post_reason),needs_approval from public.branches where id=branch;
 for item in select value from jsonb_array_elements(normalized) loop
  v:=(item->>'variantId')::uuid;expected:=(item->>'expectedQuantity')::bigint;seq:=(item->>'expectedSequence')::bigint;
  select coalesce(sum(quantity),0),coalesce(max(ledger_sequence),0) into balance,latest from public.stock_movements where organization_id=org and branch_id=branch and product_id=v;
  if balance<>expected or latest<>seq then raise exception 'Stock moved after preview. Refresh and recount before submitting.' using errcode='23514';end if;
  insert into public.inventory_count_lines select org,count_ref,id,expected,(item->>'countedQuantity')::bigint,seq,name,sku,size,color from public.products where organization_id=org and id=v;
  if not found then raise exception 'Variant unavailable.' using errcode='42501';end if;
 end loop;
 insert into inventory_private.count_intents values(count_ref,intent_payload,auth.uid());
 if not needs_approval then
  insert into public.inventory_count_decisions(id,organization_id,count_id,decision,actor_id,reason) values(count_ref,org,count_ref,'approve',auth.uid(),btrim(post_reason));
  perform inventory_private.apply_count(org,count_ref,count_ref,btrim(post_reason));
 end if;
 insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(org,auth.uid(),case when needs_approval then 'inventory.count_submitted' else 'inventory.count_posted' end,count_ref,btrim(post_reason));
 return jsonb_build_object('id',count_ref,'replayed',false);
end$$;
create function public.decide_inventory_count(org uuid,count_ref uuid,request_id uuid,decision text,post_reason text) returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare c public.inventory_counts%rowtype;intent_payload jsonb;begin
 perform 1 from public.organizations where id=org for update;
 if not public.is_owner(org) then raise exception 'Owner approval required.' using errcode='42501';end if;
 select * into c from public.inventory_counts where organization_id=org and id=count_ref;
 if c.id is null then raise exception 'Count unavailable.' using errcode='42501';end if;
 if request_id is null or decision is null or decision not in ('approve','reject') or post_reason is null or length(btrim(post_reason)) not between 5 and 300 then raise exception 'Check decision and reason.' using errcode='22023';end if;
 intent_payload:=jsonb_build_object('org',org,'count',count_ref,'decision',decision,'reason',btrim(post_reason));
 if exists(select 1 from inventory_private.count_intents where id=request_id) then
  if exists(select 1 from inventory_private.count_intents where id=request_id and payload=intent_payload and actor_id=auth.uid()) then return jsonb_build_object('id',count_ref,'replayed',true);end if;
  raise exception 'Decision reference already used with different details.' using errcode='23514';end if;
 perform public.lock_staff_subscription(org);
 if not exists(select 1 from public.branches where organization_id=org and id=c.branch_id and archived_at is null) then raise exception 'Active branch required.' using errcode='42501';end if;
 if exists(select 1 from public.inventory_count_decisions where organization_id=org and count_id=count_ref) then raise exception 'Count already decided. Refresh saved history.' using errcode='23514';end if;
 insert into public.inventory_count_decisions(id,organization_id,count_id,decision,actor_id,reason) values(request_id,org,count_ref,decision,auth.uid(),btrim(post_reason));
 if decision='approve' then perform inventory_private.apply_count(org,count_ref,request_id,btrim(post_reason));end if;
 insert into inventory_private.count_intents values(request_id,intent_payload,auth.uid());
 insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(org,auth.uid(),'inventory.count_'||decision,count_ref,btrim(post_reason));
 return jsonb_build_object('id',count_ref,'replayed',false);
end$$;
-- Approval cannot be bypassed through the older manual adjustment endpoint.
create or replace function public.post_manual_stock(org uuid,branch uuid,document uuid,movement_kind text,lines jsonb,post_reason text) returns jsonb language plpgsql volatile security definer set search_path='' as $$begin
 perform 1 from public.organizations where id=org for update;
 if not public.is_owner(org) then raise exception 'Owner permission required.' using errcode='42501';end if;
 if movement_kind is null or movement_kind not in ('opening','adjustment') then raise exception 'Use the dedicated stock workflow.' using errcode='22023';end if;
 if movement_kind='adjustment' and exists(select 1 from public.inventory_count_policy where organization_id=org and branch_id=branch and requires_approval) then raise exception 'This branch requires the stock count and approval workflow for adjustments.' using errcode='42501';end if;
 return inventory_private.post_document(org,branch,document,movement_kind,lines,post_reason,null);
end$$;

create function public.preview_inventory_count(org uuid,branch uuid,rows jsonb) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare item jsonb;p public.products%rowtype;result jsonb:='[]';seen uuid[]:='{}';row_number integer:=1;qty bigint;balance bigint;seq bigint;message text;begin
 if not public.can_read_stock(org,branch) then raise exception 'Assigned branch manager or owner permission required.' using errcode='42501';end if;
 if jsonb_typeof(rows) is distinct from 'array' then raise exception 'Invalid import rows.' using errcode='22023';end if;
 if jsonb_array_length(rows) not between 1 and 25 then raise exception 'Import 1–25 rows at a time; no rows were imported.' using errcode='22023';end if;
 for item in select value from jsonb_array_elements(rows) loop
  row_number:=row_number+1;message:=null;p:=null;qty:=null;
  if jsonb_typeof(item) is distinct from 'object' or exists(select 1 from jsonb_object_keys(item)k where k not in ('sku','countedQuantity')) then message:='Expected SKU and countedQuantity fields.';
  elsif nullif(btrim(item->>'sku'),'') is null then message:='SKU is required. Count variants without SKUs using the item picker.';
  elsif item->>'countedQuantity' is null or item->>'countedQuantity' !~ '^[0-9]{1,12}$' then message:='Count must be a whole number from 0 to 999999999999.';
  else
   qty:=(item->>'countedQuantity')::bigint;
   select * into p from public.products where organization_id=org and upper(btrim(sku))=upper(btrim(item->>'sku'));
   if p.id is null then message:='SKU not found in this organization.';
   elsif p.id=any(seen) then message:='Duplicate SKU in this import.';
   else
    seen:=array_append(seen,p.id);
    select coalesce(sum(quantity),0),coalesce(max(ledger_sequence),0) into balance,seq from public.stock_movements where organization_id=org and branch_id=branch and product_id=p.id;
    if abs(qty-balance)>1000000 then message:='Variance exceeds 1,000,000 units.';end if;
   end if;
  end if;
  result:=result||jsonb_build_array(jsonb_build_object('row',row_number,'sku',item->>'sku','error',message)||case when message is null then jsonb_build_object('variantId',p.id,'name',p.name,'size',p.size,'color',p.color,'countedQuantity',qty,'expectedQuantity',balance,'expectedSequence',seq::text) else '{}'::jsonb end);
 end loop;
 return jsonb_build_object('rows',result,'valid',not exists(select 1 from jsonb_array_elements(result)x where x->>'error' is not null));
end$$;
create function public.inventory_count_detail(org uuid,count_ref uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare c public.inventory_counts%rowtype;d public.inventory_count_decisions%rowtype;items jsonb;begin
 select * into c from public.inventory_counts where organization_id=org and id=count_ref;
 if c.id is null or not public.can_read_stock(org,c.branch_id) then raise exception 'Count unavailable.' using errcode='42501';end if;
 select * into d from public.inventory_count_decisions where organization_id=org and count_id=count_ref;
 select jsonb_agg(jsonb_build_object('variantId',product_id,'name',product_name,'sku',sku_snapshot,'size',size_snapshot,'color',color_snapshot,'expectedQuantity',expected_quantity,'countedQuantity',counted_quantity,'expectedSequence',expected_sequence::text,'variance',counted_quantity-expected_quantity) order by product_name,product_id) into items from public.inventory_count_lines where organization_id=org and count_id=count_ref;
 return jsonb_build_object('id',c.id,'branchId',c.branch_id,'branch',c.branch_name,'actorId',c.actor_id,'reason',c.reason,'createdAt',c.created_at,'state',coalesce(d.decision,'pending'),'decisionReason',d.reason,'decidedAt',d.posted_at,'decidedBy',d.actor_id,'documentId',case when d.decision='approve' and exists(select 1 from public.stock_documents where id=d.id) then d.id else null end,'lines',items);
end$$;
create function public.list_inventory_counts(org uuid,branch uuid,page_number integer default 1) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare rows jsonb;begin
 if not public.can_read_stock(org,branch) then raise exception 'Stock branch permission required.' using errcode='42501';end if;
 if page_number is null or page_number not between 1 and 100000 then raise exception 'Invalid page.' using errcode='22023';end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'reason',c.reason,'createdAt',c.created_at,'state',coalesce(d.decision,'pending')) order by c.created_at desc,c.id desc),'[]') into rows from (select * from public.inventory_counts where organization_id=org and branch_id=branch order by created_at desc,id desc limit 20 offset(page_number-1)*20)c left join public.inventory_count_decisions d on d.organization_id=org and d.count_id=c.id;
 return jsonb_build_object('rows',rows,'total',(select count(*) from public.inventory_counts where organization_id=org and branch_id=branch),'requiresApproval',coalesce((select requires_approval from public.inventory_count_policy where organization_id=org and branch_id=branch),false),'policyVersion',coalesce((select version from public.inventory_count_policy where organization_id=org and branch_id=branch),0));
end$$;

create function public.inventory_position(org uuid,branch uuid default null,search_text text default '',low_only boolean default false,page_number integer default 1,export_all boolean default false) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare rows jsonb;total integer;units numeric;zone text;begin
 if not public.is_owner(org) and not exists(select 1 from public.branches b where b.organization_id=org and public.can_read_stock(org,b.id)) then raise exception 'Stock report permission required.' using errcode='42501';end if;
 if branch is not null and not public.can_read_stock(org,branch) then raise exception 'Stock branch permission required.' using errcode='42501';end if;
 if search_text is null or length(search_text)>120 or low_only is null or export_all is null or page_number is null or page_number not between 1 and 100000 then raise exception 'Check report filters.' using errcode='22023';end if;
 select timezone into zone from public.organizations where id=org;
 with matched as materialized(
 select b.id branch_id,b.name branch_name,b.archived_at,p.*,(p.active and ps.active) effective_active,coalesce(q.quantity,0) quantity,coalesce(q.seq,0) seq,h.threshold,coalesce(h.version,0) threshold_version
 from public.branches b cross join public.products p join public.product_styles ps on ps.id=p.style_id and ps.organization_id=p.organization_id left join public.inventory_thresholds h on h.organization_id=org and h.branch_id=b.id and h.product_id=p.id
 cross join lateral(select sum(m.quantity) quantity,max(m.ledger_sequence) seq from public.stock_movements m where m.organization_id=org and m.branch_id=b.id and m.product_id=p.id)q
 where b.organization_id=org and p.organization_id=org and public.can_read_stock(org,b.id) and (branch is null or b.id=branch) and (search_text='' or strpos(lower(p.name||' '||coalesce(p.sku,'')||' '||p.size||' '||p.color),lower(btrim(search_text)))>0) and (not low_only or (b.archived_at is null and p.active and ps.active and h.threshold is not null and coalesce(q.quantity,0)<=h.threshold))
 ),paged as(select * from matched order by branch_name,name,id limit case when export_all then 5001 else 50 end offset case when export_all then 0 else (page_number-1)*50 end)
 select (select count(*) from matched),(select coalesce(sum(quantity),0) from matched),coalesce(jsonb_agg(jsonb_build_object('branchId',p.branch_id,'branch',p.branch_name,'archived',p.archived_at is not null,'variantId',p.id,'name',p.name,'sku',p.sku,'size',p.size,'color',p.color,'active',p.effective_active,'quantity',p.quantity,'expectedSequence',p.seq::text,'threshold',p.threshold,'thresholdVersion',p.threshold_version,'low',p.archived_at is null and p.effective_active and p.threshold is not null and p.quantity<=p.threshold,'transitOut',x.outgoing,'transitIn',x.incoming)||case when public.is_owner(org) then jsonb_build_object('valuePaisa',coalesce(v.value_paisa,0)::text,'estimated',coalesce(v.estimated,false),'needsReconciliation',p.quantity>0 and v.product_id is null) else '{}'::jsonb end order by p.branch_name,p.name,p.id),'[]') into total,units,rows
 from paged p left join inventory_private.stock_values v on v.organization_id=org and v.branch_id=p.branch_id and v.product_id=p.id
 cross join lateral(select coalesce(sum(l.quantity)filter(where t.source_branch_id=p.branch_id),0) outgoing,coalesce(sum(l.quantity)filter(where t.destination_branch_id=p.branch_id),0) incoming from public.inventory_transfers t join public.inventory_transfer_lines l on l.organization_id=t.organization_id and l.transfer_id=t.id and l.product_id=p.id where t.organization_id=org and exists(select 1 from public.inventory_transfer_events where transfer_id=t.id and action='dispatch') and not exists(select 1 from public.inventory_transfer_events where transfer_id=t.id and action in ('receive','cancel')))x;
 if export_all and total>5000 then raise exception 'Export exceeds 5,000 rows. Choose a branch or narrower search.' using errcode='22023';end if;
 return jsonb_build_object('rows',rows,'total',total,'onHandUnits',units::text,'timezone',zone,'asOf',statement_timestamp());
end$$;
create function public.inventory_movement_report(org uuid,branch uuid,first_day date,last_day date,search_text text default '',page_number integer default 1,export_all boolean default false) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare rows jsonb;total integer;zone text;start_at timestamptz;end_at timestamptz;begin
 if not public.can_read_stock(org,branch) then raise exception 'Stock branch report permission required.' using errcode='42501';end if;
 if first_day is null or last_day is null or first_day<date '2000-01-01' or last_day>date '2100-12-31' or last_day<first_day or last_day-first_day>365 or search_text is null or length(search_text)>120 or page_number is null or page_number not between 1 and 100000 or export_all is null then raise exception 'Choose a valid period up to 366 days and report filters.' using errcode='22023';end if;
 select timezone into zone from public.organizations where id=org;start_at:=first_day::timestamp at time zone zone;end_at:=(last_day+1)::timestamp at time zone zone;
 with matched as materialized(select * from public.products p where p.organization_id=org and (search_text='' or strpos(lower(p.name||' '||coalesce(p.sku,'')||' '||p.size||' '||p.color),lower(btrim(search_text)))>0)),paged as(select * from matched order by name,id limit case when export_all then 5001 else 50 end offset case when export_all then 0 else (page_number-1)*50 end)
 select (select count(*) from matched),coalesce(jsonb_agg(jsonb_build_object('variantId',p.id,'name',p.name,'sku',p.sku,'size',p.size,'color',p.color,'opening',q.opening::text,'incoming',q.incoming::text,'outgoing',q.outgoing::text,'closing',q.closing::text,'current',q.current::text,'movements',q.n,'adjustments',q.adjustments::text,'transfers',q.transfers::text,'reconciled',q.opening+q.incoming-q.outgoing=q.closing) order by p.name,p.id),'[]') into total,rows
 from paged p cross join lateral(select coalesce(sum(quantity)filter(where created_at<start_at),0) opening,coalesce(sum(quantity)filter(where created_at>=start_at and created_at<end_at and quantity>0),0) incoming,coalesce(-sum(quantity)filter(where created_at>=start_at and created_at<end_at and quantity<0),0) outgoing,coalesce(sum(quantity)filter(where created_at<end_at),0) closing,coalesce(sum(quantity),0) current,count(*)filter(where created_at>=start_at and created_at<end_at)n,coalesce(sum(quantity)filter(where created_at>=start_at and created_at<end_at and kind='adjustment'),0) adjustments,coalesce(sum(quantity)filter(where created_at>=start_at and created_at<end_at and kind='transfer'),0) transfers from public.stock_movements where organization_id=org and branch_id=branch and product_id=p.id)q;
 if export_all and total>5000 then raise exception 'Export exceeds 5,000 rows. Narrow your search.' using errcode='22023';end if;
 return jsonb_build_object('rows',rows,'total',total,'branchId',branch,'branch',(select name from public.branches where id=branch),'timezone',zone,'from',first_day,'until',last_day,'asOf',statement_timestamp());
end$$;
revoke all on function public.save_inventory_setting(uuid,uuid,uuid,uuid,bigint,boolean,integer,text),public.submit_inventory_count(uuid,uuid,uuid,jsonb,text),public.decide_inventory_count(uuid,uuid,uuid,text,text),public.preview_inventory_count(uuid,uuid,jsonb),public.inventory_count_detail(uuid,uuid),public.list_inventory_counts(uuid,uuid,integer),public.inventory_position(uuid,uuid,text,boolean,integer,boolean),public.inventory_movement_report(uuid,uuid,date,date,text,integer,boolean) from public,anon;
grant execute on function public.save_inventory_setting(uuid,uuid,uuid,uuid,bigint,boolean,integer,text),public.submit_inventory_count(uuid,uuid,uuid,jsonb,text),public.decide_inventory_count(uuid,uuid,uuid,text,text),public.preview_inventory_count(uuid,uuid,jsonb),public.inventory_count_detail(uuid,uuid),public.list_inventory_counts(uuid,uuid,integer),public.inventory_position(uuid,uuid,text,boolean,integer,boolean),public.inventory_movement_report(uuid,uuid,date,date,text,integer,boolean) to authenticated;
revoke all on all functions in schema inventory_private from public,anon,authenticated;
commit;
