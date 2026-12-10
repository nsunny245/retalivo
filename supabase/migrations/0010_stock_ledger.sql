-- INV-02: append-only branch/variant ledger, document retries and serialized deductions.
create schema if not exists inventory_private;
revoke all on schema inventory_private from public,anon,authenticated;
alter table public.organizations add column inventory_revision bigint not null default 0;
create table public.stock_documents(
 id uuid primary key,organization_id uuid not null references public.organizations(id),branch_id uuid not null,
 kind text not null check(kind in ('opening','receipt','sale','return','adjustment','transfer')),
 source_id uuid,actor_id uuid not null references auth.users(id),reason text not null check(length(btrim(reason)) between 5 and 300),
 branch_name text not null,request_payload jsonb not null,posted_at timestamptz not null default clock_timestamp(),
 unique(organization_id,id),foreign key(organization_id,branch_id) references public.branches(organization_id,id)
);
create unique index stock_source_once on public.stock_documents(organization_id,branch_id,kind,source_id) where source_id is not null;
alter table public.stock_movements add column document_id uuid,add column actor_id uuid references auth.users(id),add column product_name text,add column sku_snapshot text,add column size_snapshot text,add column color_snapshot text,add column balance_after bigint,add column ledger_sequence bigint,add column snapshot_source text not null default 'legacy' check(snapshot_source in ('legacy','posted'));
alter table public.stock_movements add foreign key(organization_id,document_id) references public.stock_documents(organization_id,id);
update public.stock_movements m set product_name=p.name,sku_snapshot=p.sku,size_snapshot=p.size,color_snapshot=p.color from public.products p where p.organization_id=m.organization_id and p.id=m.product_id;
create unique index stock_ledger_sequence on public.stock_movements(organization_id,ledger_sequence) where ledger_sequence is not null;
create index stock_variant_history on public.stock_movements(organization_id,branch_id,product_id,created_at,id);
create index stock_branch_history on public.stock_movements(organization_id,branch_id,created_at desc,id);
create function public.can_read_stock(org uuid,branch uuid) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.branches b where b.organization_id=org and b.id=branch) and (public.is_owner(org) or exists(select 1 from public.memberships m join public.branch_grants g on g.organization_id=m.organization_id and g.user_id=m.user_id where m.organization_id=org and m.user_id=auth.uid() and m.role='manager' and g.branch_id=branch))
$$;
revoke all on function public.can_read_stock(uuid,uuid) from public,anon;grant execute on function public.can_read_stock(uuid,uuid) to authenticated;
alter table public.stock_documents enable row level security;
revoke all on public.stock_documents from anon,authenticated;grant select on public.stock_documents to authenticated;
create policy stock_document_read on public.stock_documents for select to authenticated using(public.can_read_stock(organization_id,branch_id));
create policy stock_manager_read on public.stock_movements for select to authenticated using(public.can_read_stock(organization_id,branch_id));
create function inventory_private.immutable() returns trigger language plpgsql set search_path='' as $$begin raise exception 'Posted stock history cannot be edited or deleted. Post a reasoned adjustment instead.' using errcode='42501';end$$;
create trigger stock_document_immutable before update or delete on public.stock_documents for each row execute function inventory_private.immutable();
create trigger stock_movement_immutable before update or delete on public.stock_movements for each row execute function inventory_private.immutable();
-- Every insertion path, including privileged integrations, participates in the same lock.
-- Updating the serialization row also rejects stale REPEATABLE READ/SERIALIZABLE writers.
create function inventory_private.guard_movement() returns trigger language plpgsql security definer set search_path='' as $$
declare balance bigint;d public.stock_documents%rowtype;p public.products%rowtype;begin
 update public.organizations set inventory_revision=inventory_revision+1 where id=new.organization_id returning inventory_revision into new.ledger_sequence;
 if not found then raise exception 'Organization unavailable.' using errcode='42501';end if;
 select coalesce(sum(quantity),0) into balance from public.stock_movements where organization_id=new.organization_id and branch_id=new.branch_id and product_id=new.product_id;
 if balance+new.quantity<0 then raise exception 'Insufficient stock. Refresh the balance and reduce the deduction.' using errcode='23514';end if;
 if balance+new.quantity>999999999999 then raise exception 'Stock quantity exceeds the supported range.' using errcode='22023';end if;
 if new.kind='opening' and exists(select 1 from public.stock_movements where organization_id=new.organization_id and branch_id=new.branch_id and product_id=new.product_id) then raise exception 'Opening stock is allowed only before the first movement for this variant and branch.' using errcode='23514';end if;
 if new.kind in ('opening','receipt','return') and new.quantity<0 or new.kind='sale' and new.quantity>0 then raise exception 'Movement direction does not match its kind.' using errcode='22023';end if;
 select * into p from public.products where organization_id=new.organization_id and id=new.product_id;
 if p.id is null then raise exception 'Variant unavailable.' using errcode='42501';end if;
 new.product_name:=p.name;new.sku_snapshot:=p.sku;new.size_snapshot:=p.size;new.color_snapshot:=p.color;new.balance_after:=balance+new.quantity;
 if new.document_id is not null then
  select * into d from public.stock_documents where organization_id=new.organization_id and id=new.document_id;
  if d.id is null or d.branch_id<>new.branch_id or d.kind<>new.kind or d.id<>new.reference then raise exception 'Stock document does not match this movement.' using errcode='23514';end if;
  new.actor_id:=d.actor_id;new.reason:=d.reason;new.created_at:=d.posted_at;new.snapshot_source:='posted';
 else
  raise exception 'Every new movement requires a posted stock document.' using errcode='23514';
 end if;
 return new;
end$$;
create trigger stock_insert_guard before insert on public.stock_movements for each row execute function inventory_private.guard_movement();

-- Shared transaction core. Receiving/POS/returns/transfer workflows must call this
-- inside their own document transaction. It is never executable by a client role.
create function inventory_private.post_document(org uuid,branch uuid,document uuid,movement_kind text,lines jsonb,post_reason text,source uuid default null) returns jsonb
language plpgsql volatile security definer set search_path='' as $$
declare item jsonb;normalized jsonb:='[]'::jsonb;payload jsonb;existing public.stock_documents%rowtype;p public.products%rowtype;variant uuid;delta integer;expected bigint;balance bigint;stamp timestamptz:=clock_timestamp();branch_name text;actor uuid:=auth.uid();begin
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
 -- Serialize before the retry/source/expected-balance checks.
 perform 1 from public.organizations where id=org for update;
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
create function public.post_manual_stock(org uuid,branch uuid,document uuid,movement_kind text,lines jsonb,post_reason text) returns jsonb
language plpgsql security definer set search_path='' as $$begin
 if not public.is_owner(org) then raise exception 'Owner permission required.' using errcode='42501';end if;
 if movement_kind is null or movement_kind not in ('opening','adjustment') then raise exception 'Use the receiving, checkout, return or transfer workflow for this movement kind.' using errcode='22023';end if;
 return inventory_private.post_document(org,branch,document,movement_kind,lines,post_reason,null);
end$$;
create function public.stock_overview(org uuid,branch uuid,search_text text default '',page_number integer default 1) returns jsonb
language plpgsql stable security definer set search_path='' as $$declare rows jsonb;total integer;begin
 if not public.can_read_stock(org,branch) then raise exception 'Stock branch permission required.' using errcode='42501';end if;
 if search_text is null or length(search_text)>120 or page_number is null or page_number not between 1 and 100000 then raise exception 'Check stock filters.' using errcode='22023';end if;
 with variants as materialized(
 select p.*,s.active style_active from public.products p join public.product_styles s on s.id=p.style_id and s.organization_id=p.organization_id where p.organization_id=org and (search_text='' or strpos(lower(p.name||' '||coalesce(p.sku,'')||' '||coalesce(p.barcode,'')||' '||p.size||' '||p.color),lower(btrim(search_text)))>0)
 ), paged as (select * from variants order by name,size,color,id limit 24 offset (page_number-1)*24)
 select (select count(*) from variants),coalesce(jsonb_agg(jsonb_build_object('id',p.id,'styleId',p.style_id,'name',p.name,'sku',p.sku,'size',p.size,'color',p.color,'active',p.active and p.style_active,'quantity',coalesce(m.quantity,0),'movementCount',m.n) order by p.name,p.size,p.color,p.id),'[]'::jsonb) into total,rows
 from paged p cross join lateral(select sum(quantity) quantity,count(*) n from public.stock_movements where organization_id=org and branch_id=branch and product_id=p.id)m;
 return jsonb_build_object('rows',rows,'total',total);
end$$;
create function public.stock_variant(org uuid,branch uuid,variant uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$declare result jsonb;begin
 if not public.can_read_stock(org,branch) then raise exception 'Stock branch permission required.' using errcode='42501';end if;
 select jsonb_build_object('id',p.id,'styleId',p.style_id,'name',p.name,'sku',p.sku,'size',p.size,'color',p.color,'active',p.active and s.active,'quantity',coalesce(m.quantity,0),'movementCount',m.n) into result
 from public.products p join public.product_styles s on s.id=p.style_id and s.organization_id=p.organization_id cross join lateral(select sum(quantity) quantity,count(*) n from public.stock_movements where organization_id=org and branch_id=branch and product_id=p.id)m where p.organization_id=org and p.id=variant;
 if result is null then raise exception 'Variant unavailable.' using errcode='42501';end if;return result;
end$$;
create function public.stock_history(org uuid,branch uuid,variant uuid,first_day date,last_day date,kind_filter text default '',page_number integer default 1) returns jsonb
language plpgsql stable security definer set search_path='' as $$declare zone text;rows jsonb;total integer;start_at timestamptz;end_at timestamptz;opening bigint;closing bigint;current_balance bigint;begin
 if not public.can_read_stock(org,branch) then raise exception 'Stock branch permission required.' using errcode='42501';end if;
 if first_day is null or last_day is null or first_day<date '2000-01-01' or last_day>date '2100-12-31' or last_day<first_day or last_day-first_day>365 or kind_filter is null or kind_filter not in ('','opening','receipt','sale','return','adjustment','transfer') or page_number is null or page_number not between 1 and 100000 then raise exception 'Choose a valid period up to 366 days, kind and page.' using errcode='22023';end if;
 if variant is not null and not exists(select 1 from public.products where organization_id=org and id=variant) then raise exception 'Variant unavailable.' using errcode='42501';end if;
 select timezone into zone from public.organizations where id=org;start_at:=first_day::timestamp at time zone zone;end_at:=(last_day+1)::timestamp at time zone zone;
 with matched as materialized(select m.* from public.stock_movements m where m.organization_id=org and m.branch_id=branch and (variant is null or m.product_id=variant) and m.created_at>=start_at and m.created_at<end_at and (kind_filter='' or m.kind=kind_filter)),paged as(select * from matched order by created_at desc,ledger_sequence desc nulls last,id desc limit 50 offset (page_number-1)*50)
 select (select count(*) from matched),coalesce(jsonb_agg(jsonb_build_object('id',m.id,'documentId',m.document_id,'reference',m.reference,'variantId',m.product_id,'name',m.product_name,'sku',m.sku_snapshot,'size',m.size_snapshot,'color',m.color_snapshot,'kind',m.kind,'quantity',m.quantity,'balanceAfter',m.balance_after,'reason',m.reason,'actorId',m.actor_id,'postedAt',m.created_at,'snapshotSource',m.snapshot_source,'sequence',m.ledger_sequence) order by m.created_at desc,m.ledger_sequence desc nulls last,m.id desc),'[]'::jsonb) into total,rows from paged m;
 if variant is not null then
  select coalesce(sum(quantity) filter(where created_at<start_at),0),coalesce(sum(quantity) filter(where created_at<end_at),0),coalesce(sum(quantity),0) into opening,closing,current_balance from public.stock_movements where organization_id=org and branch_id=branch and product_id=variant;
 end if;
 return jsonb_build_object('rows',rows,'total',total,'timezone',zone,'asOf',statement_timestamp(),'opening',opening,'closing',closing,'current',current_balance);
end$$;
revoke all on all functions in schema inventory_private from public,anon,authenticated;
revoke all on function public.post_manual_stock(uuid,uuid,uuid,text,jsonb,text),public.stock_overview(uuid,uuid,text,integer),public.stock_variant(uuid,uuid,uuid),public.stock_history(uuid,uuid,uuid,date,date,text,integer) from public,anon;
grant execute on function public.post_manual_stock(uuid,uuid,uuid,text,jsonb,text),public.stock_overview(uuid,uuid,text,integer),public.stock_variant(uuid,uuid,uuid),public.stock_history(uuid,uuid,uuid,date,date,text,integer) to authenticated;
