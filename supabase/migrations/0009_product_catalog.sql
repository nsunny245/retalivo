-- INV-01: a style groups sellable variants; existing product IDs retain stock/sale references.
create table public.product_styles(
 id uuid primary key default gen_random_uuid(),organization_id uuid not null references public.organizations(id),
 name text not null check(length(btrim(name)) between 2 and 120),category text not null default '' check(length(category)<=80),
 active boolean not null default true,version integer not null default 1 check(version>0),created_at timestamptz not null default now(),updated_at timestamptz not null default clock_timestamp(),unique(organization_id,id)
);
insert into public.product_styles(id,organization_id,name,active) select id,organization_id,name,active from public.products;
alter table public.products add column style_id uuid,add column barcode text,add column size text not null default '',add column color text not null default '',add column version integer not null default 1,add column created_at timestamptz not null default now(),add column updated_at timestamptz not null default clock_timestamp();
update public.products set style_id=id;
alter table public.products alter column style_id set not null,alter column sku drop not null;
alter table public.products add foreign key(organization_id,style_id) references public.product_styles(organization_id,id),add check(length(size)<=50 and length(color)<=50),add check(version>0),add check(price_paisa<=99999999999);
-- Preserve supplied legacy identifiers. New/edited identifiers are canonical uppercase ASCII.
alter table public.products drop constraint products_organization_id_sku_key;
create unique index product_sku_tenant on public.products(organization_id,upper(btrim(sku))) where nullif(btrim(sku),'') is not null;
create unique index product_barcode_tenant on public.products(organization_id,upper(btrim(barcode))) where barcode is not null;
create unique index product_variant_options on public.products(organization_id,style_id,lower(btrim(size)),lower(btrim(color)));
create index product_style_lookup on public.products(organization_id,style_id);
create table public.product_costs(
 organization_id uuid not null,product_id uuid not null,cost_paisa bigint not null check(cost_paisa between 0 and 99999999999),
 primary key(organization_id,product_id),foreign key(organization_id,product_id) references public.products(organization_id,id)
);
insert into public.product_costs(organization_id,product_id,cost_paisa) select organization_id,id,cost_paisa from public.products;
alter table public.products drop column cost_paisa;

create function public.can_read_catalog(org uuid) returns boolean language sql stable security definer set search_path='' as $$
 select public.is_owner(org) or exists(select 1 from public.memberships m join public.branch_grants g on g.organization_id=m.organization_id and g.user_id=m.user_id where m.organization_id=org and m.user_id=auth.uid() and m.role in ('manager','cashier'))
$$;
revoke all on function public.can_read_catalog(uuid) from public,anon;grant execute on function public.can_read_catalog(uuid) to authenticated;
alter table public.product_styles enable row level security;alter table public.product_costs enable row level security;
revoke all on public.product_styles,public.product_costs from anon,authenticated;
grant select on public.product_styles,public.product_costs to authenticated;
create policy catalog_style_read on public.product_styles for select to authenticated using(public.can_read_catalog(organization_id));
create policy catalog_variant_read on public.products for select to authenticated using(public.can_read_catalog(organization_id));
create policy catalog_cost_owner on public.product_costs for select to authenticated using(public.is_owner(organization_id));

-- Caller-chosen new UUIDs make create retries safe; versions protect every edit.
create function public.save_catalog_style(org uuid,style uuid,expected_version integer,product_name text,product_category text,is_active boolean,change_reason text) returns uuid
language plpgsql security definer set search_path='' as $$declare old public.product_styles%rowtype;begin
 if not public.is_owner(org) then raise exception 'Owner permission required.' using errcode='42501';end if;
 perform public.lock_staff_subscription(org);
 if style is null or product_name is null or length(btrim(product_name)) not between 2 and 120 or product_category is null or length(btrim(product_category))>80 or is_active is null or change_reason is null or length(btrim(change_reason)) not between 5 and 300 then raise exception 'Check the product name, category, status and reason.' using errcode='22023';end if;
 select * into old from public.product_styles where id=style;
 if old.id is not null and old.organization_id<>org then raise exception 'Product unavailable.' using errcode='42501';end if;
 if expected_version=0 then
  if old.id is not null then
   if old.version=1 and old.name=btrim(product_name) and old.category=btrim(product_category) and old.active=is_active then return style;end if;
   raise exception 'This product changed. Refresh before editing.' using errcode='23514';
  end if;
  insert into public.product_styles(id,organization_id,name,category,active) values(style,org,btrim(product_name),btrim(product_category),is_active);
 else
  if old.id is null or expected_version is null or expected_version<>old.version then raise exception 'This product changed. Refresh before editing.' using errcode='23514';end if;
  update public.product_styles set name=btrim(product_name),category=btrim(product_category),active=is_active,version=version+1,updated_at=clock_timestamp() where id=style and organization_id=org;
  -- Product names remain useful to older stock/sale readers; variant identities do not change.
  update public.products set name=btrim(product_name),version=version+1,updated_at=clock_timestamp() where organization_id=org and style_id=style;
 end if;
 insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(org,auth.uid(),case when expected_version=0 then 'catalog.style_created' else 'catalog.style_updated' end,style,btrim(change_reason));return style;
end$$;
create function public.save_catalog_variant(org uuid,style uuid,variant uuid,expected_version integer,variant_sku text,variant_barcode text,variant_size text,variant_color text,selling_paisa bigint,unit_cost_paisa bigint,is_active boolean,change_reason text) returns uuid
language plpgsql security definer set search_path='' as $$declare old public.products%rowtype;s public.product_styles%rowtype;sku_value text:=nullif(upper(btrim(variant_sku)),'');barcode_value text:=nullif(upper(btrim(variant_barcode)),'');begin
 if not public.is_owner(org) then raise exception 'Owner permission required.' using errcode='42501';end if;
 perform public.lock_staff_subscription(org);
 select * into s from public.product_styles where id=style and organization_id=org;
 if s.id is null then raise exception 'Product unavailable.' using errcode='42501';end if;
 if variant is null or variant_size is null or variant_color is null or length(btrim(variant_size))>50 or length(btrim(variant_color))>50 or (sku_value is not null and sku_value !~ '^[A-Z0-9][A-Z0-9._/-]{0,79}$') or (barcode_value is not null and barcode_value !~ '^[A-Z0-9][A-Z0-9._/-]{0,79}$') or selling_paisa is null or selling_paisa not between 1 and 99999999999 or unit_cost_paisa is null or unit_cost_paisa not between 0 and 99999999999 or is_active is null or change_reason is null or length(btrim(change_reason)) not between 5 and 300 then raise exception 'Check variant options, identifiers, prices, status and reason.' using errcode='22023';end if;
 select * into old from public.products where id=variant;
 if old.id is not null and (old.organization_id<>org or old.style_id<>style) then raise exception 'Variant unavailable.' using errcode='42501';end if;
 if expected_version=0 and old.id is not null then
  if old.version=1 and old.sku is not distinct from sku_value and old.barcode is not distinct from barcode_value and old.size=btrim(variant_size) and old.color=btrim(variant_color) and old.price_paisa=selling_paisa and old.active=is_active and exists(select 1 from public.product_costs c where c.organization_id=org and c.product_id=variant and c.cost_paisa=unit_cost_paisa) then return variant;end if;
  raise exception 'This variant changed. Refresh before editing.' using errcode='23514';
 end if;
 if exists(select 1 from public.products p where p.organization_id=org and p.id<>variant and sku_value is not null and upper(btrim(p.sku))=sku_value) then raise exception 'This SKU is already used in your catalog, including inactive variants.' using errcode='23505';end if;
 if exists(select 1 from public.products p where p.organization_id=org and p.id<>variant and barcode_value is not null and upper(btrim(p.barcode))=barcode_value) then raise exception 'This barcode is already used in your catalog, including inactive variants.' using errcode='23505';end if;
 if exists(select 1 from public.products p where p.organization_id=org and p.style_id=style and p.id<>variant and lower(btrim(p.size))=lower(btrim(variant_size)) and lower(btrim(p.color))=lower(btrim(variant_color))) then raise exception 'This product already has that size/color combination.' using errcode='23505';end if;
 if expected_version=0 then
  insert into public.products(id,organization_id,style_id,name,sku,barcode,size,color,price_paisa,active) values(variant,org,style,s.name,sku_value,barcode_value,btrim(variant_size),btrim(variant_color),selling_paisa,is_active);
 else
  if old.id is null or expected_version is null or old.version<>expected_version then raise exception 'This variant changed. Refresh before editing.' using errcode='23514';end if;
  update public.products set sku=sku_value,barcode=barcode_value,size=btrim(variant_size),color=btrim(variant_color),price_paisa=selling_paisa,active=is_active,version=version+1,updated_at=clock_timestamp() where id=variant and organization_id=org;
 end if;
 insert into public.product_costs(organization_id,product_id,cost_paisa) values(org,variant,unit_cost_paisa) on conflict(organization_id,product_id) do update set cost_paisa=excluded.cost_paisa;
 insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(org,auth.uid(),case when expected_version=0 then 'catalog.variant_created' else 'catalog.variant_updated' end,variant,btrim(change_reason));return variant;
end$$;
create function public.catalog_stock(org uuid,branch uuid default null,style uuid default null) returns jsonb
language plpgsql stable security definer set search_path='' as $$declare result jsonb;begin
 if not public.can_read_catalog(org) or (branch is not null and (not public.has_branch_access(org,branch) or not exists(select 1 from public.branches where organization_id=org and id=branch))) then raise exception 'Catalog branch permission required.' using errcode='42501';end if;
 if style is not null and not exists(select 1 from public.product_styles where id=style and organization_id=org) then raise exception 'Product unavailable.' using errcode='42501';end if;
 select coalesce(jsonb_agg(jsonb_build_object('variantId',p.id,'branchId',b.id,'branchName',b.name,'quantity',coalesce(m.quantity,0)) order by b.name,p.id),'[]'::jsonb) into result
 from public.products p join public.branches b on b.organization_id=p.organization_id and (branch is null or b.id=branch) and public.has_branch_access(org,b.id)
 left join lateral(select sum(x.quantity) quantity from public.stock_movements x where x.organization_id=org and x.product_id=p.id and x.branch_id=b.id)m on true
 where p.organization_id=org and (style is null or p.style_id=style);
 return result;
end$$;
revoke all on function public.save_catalog_style(uuid,uuid,integer,text,text,boolean,text),public.save_catalog_variant(uuid,uuid,uuid,integer,text,text,text,text,bigint,bigint,boolean,text),public.catalog_stock(uuid,uuid,uuid) from public,anon;
grant execute on function public.save_catalog_style(uuid,uuid,integer,text,text,boolean,text),public.save_catalog_variant(uuid,uuid,uuid,integer,text,text,text,text,bigint,bigint,boolean,text),public.catalog_stock(uuid,uuid,uuid) to authenticated;
create function public.search_catalog(org uuid,search_text text default '',category_filter text default '',status_filter text default 'active',page_number integer default 1) returns jsonb
language plpgsql stable security definer set search_path='' as $$declare rows jsonb;total integer;categories jsonb;begin
 if not public.can_read_catalog(org) then raise exception 'Catalog permission required.' using errcode='42501';end if;
 if search_text is null or length(search_text)>120 or category_filter is null or length(category_filter)>80 or status_filter is null or status_filter not in ('active','inactive','all') or page_number is null or page_number not between 1 and 100000 then raise exception 'Check catalog filters.' using errcode='22023';end if;
 with matched as materialized (
 select s.* from public.product_styles s where s.organization_id=org and (status_filter='all' or s.active=(status_filter='active')) and (category_filter='' or lower(s.category)=lower(btrim(category_filter))) and (search_text='' or strpos(lower(s.name),lower(btrim(search_text)))>0 or exists(select 1 from public.products p where p.organization_id=org and p.style_id=s.id and (strpos(lower(coalesce(p.sku,'')),lower(btrim(search_text)))>0 or strpos(lower(coalesce(p.barcode,'')),lower(btrim(search_text)))>0 or strpos(lower(p.size||' '||p.color),lower(btrim(search_text)))>0)))
 ), paged as (select * from matched order by name,id limit 24 offset (page_number-1)*24)
 select (select count(*) from matched),coalesce(jsonb_agg(jsonb_build_object('id',s.id,'name',s.name,'category',s.category,'active',s.active,'variantCount',v.n,'activeVariants',v.active_n,'minPrice',v.min_price,'maxPrice',v.max_price) order by s.name,s.id),'[]'::jsonb)
 into total,rows from paged s cross join lateral(select count(*) n,count(*) filter(where p.active) active_n,min(p.price_paisa) min_price,max(p.price_paisa) max_price from public.products p where p.organization_id=org and p.style_id=s.id)v;
 select coalesce(jsonb_agg(q.category order by q.category),'[]'::jsonb) into categories from (select distinct category from public.product_styles where organization_id=org and category<>'' order by category limit 200)q;
 return jsonb_build_object('rows',rows,'total',total,'page',page_number,'categories',categories);
end$$;
revoke all on function public.search_catalog(uuid,text,text,text,integer) from public,anon;
grant execute on function public.search_catalog(uuid,text,text,text,integer) to authenticated;
