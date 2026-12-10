-- Revalidate stock permissions after waiting for any concurrent organization change.
create or replace function inventory_private.post_document(org uuid,branch uuid,document uuid,movement_kind text,lines jsonb,post_reason text,source uuid default null) returns jsonb
language plpgsql volatile security definer set search_path='' as $$
declare item jsonb;normalized jsonb:='[]'::jsonb;payload jsonb;existing public.stock_documents%rowtype;p public.products%rowtype;variant uuid;delta integer;expected bigint;balance bigint;stamp timestamptz:=clock_timestamp();branch_name text;actor uuid:=auth.uid();begin
 perform 1 from public.organizations where id=org for update;
 if actor is null or not public.can_read_catalog(org) or not public.has_branch_access(org,branch) then raise exception 'Stock branch permission required.' using errcode='42501';end if;
 if movement_kind in ('opening','adjustment','return') and not public.is_owner(org) then raise exception 'Owner permission required for this stock operation.' using errcode='42501';end if;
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
revoke all on all functions in schema inventory_private from public,anon,authenticated;
