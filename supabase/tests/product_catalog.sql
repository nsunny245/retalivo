-- Synthetic rollback-only INV-01 acceptance fixtures. No passwords or real stock are created.
begin;
create temporary table cat_ids(key text primary key,value uuid not null);grant all on cat_ids to authenticated,anon;
insert into cat_ids values('owner',gen_random_uuid()),('owner_two',gen_random_uuid()),('manager',gen_random_uuid()),('cashier',gen_random_uuid()),('worker',gen_random_uuid()),('style',gen_random_uuid()),('variant_a',gen_random_uuid()),('variant_b',gen_random_uuid()),('blank_style',gen_random_uuid()),('blank_variant',gen_random_uuid());
insert into auth.users(id,email,email_confirmed_at,aud,role) select value,'catalog-fixture-'||value::text||'@example.invalid',now(),'authenticated','authenticated' from cat_ids where key in ('owner','owner_two','manager','cashier','worker');
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='owner'),true);
insert into cat_ids values('org',public.bootstrap_organization('Catalog fixture','Main','Asia/Karachi'));
insert into cat_ids select 'branch',id from public.branches where organization_id=(select value from cat_ids where key='org');
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='owner_two'),true);
insert into cat_ids values('org_two',public.bootstrap_organization('Other catalog fixture','Other','Asia/Karachi'));
reset role;
update public.subscriptions set state='active',expires_at=now()+interval '1 day' where organization_id in(select value from cat_ids where key in ('org','org_two'));
insert into cat_ids values('branch_two',gen_random_uuid());
insert into public.branches(id,organization_id,name) values((select value from cat_ids where key='branch_two'),(select value from cat_ids where key='org'),'Unassigned branch');
insert into public.memberships(organization_id,user_id,role) select (select value from cat_ids where key='org'),value,key from cat_ids where key in ('manager','cashier') union all select (select value from cat_ids where key='org'),value,'employee' from cat_ids where key='worker';
insert into public.branch_grants(organization_id,user_id,branch_id) select (select value from cat_ids where key='org'),value,(select value from cat_ids where key='branch') from cat_ids where key in ('manager','cashier','worker');
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='owner'),true);
select public.save_catalog_style((select value from cat_ids where key='org'),(select value from cat_ids where key='style'),0,'Linen Shirt','Apparel',true,'Create fixture product');
select public.save_catalog_variant((select value from cat_ids where key='org'),(select value from cat_ids where key='style'),(select value from cat_ids where key='variant_a'),0,'shirt-s','001001','S','Blue',250050,100025,true,'Create small blue variant');
select public.save_catalog_variant((select value from cat_ids where key='org'),(select value from cat_ids where key='style'),(select value from cat_ids where key='variant_b'),0,'shirt-m','001002','M','Blue',260000,110000,true,'Create medium blue variant');
-- Exact retries must not duplicate records or audit entries.
select public.save_catalog_style((select value from cat_ids where key='org'),(select value from cat_ids where key='style'),0,'Linen Shirt','Apparel',true,'Create fixture product');
select public.save_catalog_variant((select value from cat_ids where key='org'),(select value from cat_ids where key='style'),(select value from cat_ids where key='variant_a'),0,'shirt-s','001001','S','Blue',250050,100025,true,'Create small blue variant');
select public.save_catalog_style((select value from cat_ids where key='org'),(select value from cat_ids where key='blank_style'),0,'Standard Item','',true,'Create standard fixture');
select public.save_catalog_variant((select value from cat_ids where key='org'),(select value from cat_ids where key='blank_style'),(select value from cat_ids where key='blank_variant'),0,'','','','',100,0,true,'Create standard variant');
do $$declare org uuid:=(select value from cat_ids where key='org');style uuid:=(select value from cat_ids where key='style');begin
 if (select count(*) from public.products where organization_id=org and style_id=style)<>2 then raise exception 'FAIL variant creation/retry';end if;
 if (select count(*) from public.audit_events where organization_id=org and action='catalog.variant_created')<>3 then raise exception 'FAIL duplicate create audit';end if;
 if (select sku from public.products where id=(select value from cat_ids where key='variant_a'))<>'SHIRT-S' then raise exception 'FAIL SKU canonicalization';end if;
 begin perform public.save_catalog_variant(org,style,gen_random_uuid(),0,'shirt-s','other','L','Blue',100,0,true,'Duplicate SKU fixture');raise exception 'FAIL duplicate SKU';exception when unique_violation then null;end;
 begin perform public.save_catalog_variant(org,style,gen_random_uuid(),0,'other','001002','L','Blue',100,0,true,'Duplicate barcode fixture');raise exception 'FAIL duplicate barcode';exception when unique_violation then null;end;
 begin perform public.save_catalog_variant(org,style,gen_random_uuid(),0,'other','other','s',' blue ',100,0,true,'Duplicate options fixture');raise exception 'FAIL duplicate options';exception when unique_violation then null;end;
 begin perform public.save_catalog_variant(org,style,gen_random_uuid(),0,'bad code','','L','Blue',100,0,true,'Invalid identifier fixture');raise exception 'FAIL invalid identifier';exception when invalid_parameter_value then null;end;
 begin perform public.save_catalog_variant(org,style,gen_random_uuid(),0,'other','','L','Blue',0,0,true,'Zero selling price fixture');raise exception 'FAIL zero price';exception when invalid_parameter_value then null;end;
 begin update public.products set price_paisa=1 where organization_id=org;raise exception 'FAIL direct product write';exception when insufficient_privilege then null;end;
 begin delete from public.product_styles where id=style;raise exception 'FAIL destructive style delete';exception when insufficient_privilege then null;end;
end$$;
reset role;
-- Ledger fixtures use the same document path as opening stock.
select inventory_private.post_document((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),gen_random_uuid(),'opening',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',7,'expectedQuantity',0),jsonb_build_object('variantId',(select value from cat_ids where key='variant_b'),'quantity',3,'expectedQuantity',0)),'Synthetic catalog stock fixture',null);
select inventory_private.post_document((select value from cat_ids where key='org'),(select value from cat_ids where key='branch_two'),gen_random_uuid(),'opening',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',11,'expectedQuantity',0)),'Synthetic other branch stock',null);
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='manager'),true);
do $$declare r jsonb;org uuid:=(select value from cat_ids where key='org');style uuid:=(select value from cat_ids where key='style');begin
 r:=public.catalog_stock(org,null,style);
 if jsonb_array_length(r)<>2 or (select sum((x->>'quantity')::int) from jsonb_array_elements(r)x)<>10 then raise exception 'FAIL branch stock / variant isolation';end if;
 if not exists(select 1 from jsonb_array_elements(r)x where x->>'variantId'=(select value::text from cat_ids where key='variant_a') and (x->>'quantity')::integer=7) or not exists(select 1 from jsonb_array_elements(r)x where x->>'variantId'=(select value::text from cat_ids where key='variant_b') and (x->>'quantity')::integer=3) then raise exception 'FAIL per-variant stock identity';end if;
 if exists(select 1 from public.product_costs where organization_id=org) then raise exception 'FAIL manager cost leak';end if;
 if (select count(*) from public.products where organization_id=org)<>3 then raise exception 'FAIL manager public catalog';end if;
 begin perform public.catalog_stock(org,(select value from cat_ids where key='branch_two'),style);raise exception 'FAIL unassigned branch stock';exception when insufficient_privilege then null;end;
 begin perform public.save_catalog_style(org,style,1,'Manager overwrite','',true,'Unauthorized owner action');raise exception 'FAIL manager write';exception when insufficient_privilege then null;end;
 r:=public.search_catalog(org,'001002','apparel','active',1);if (r->>'total')::integer<>1 or r->'rows'->0->>'name'<>'Linen Shirt' then raise exception 'FAIL barcode/category search';end if;
 r:=public.search_catalog(org,'%','','all',1);if (r->>'total')::integer<>0 then raise exception 'FAIL wildcard search';end if;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='cashier'),true);
do $$begin
 if (public.search_catalog((select value from cat_ids where key='org'),'','','all',1)->>'total')::integer<>2 then raise exception 'FAIL cashier catalog';end if;
 if exists(select 1 from public.product_costs) then raise exception 'FAIL cashier cost leak';end if;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='worker'),true);
do $$begin
 if exists(select 1 from public.products) or exists(select 1 from public.product_styles) or exists(select 1 from public.product_costs) then raise exception 'FAIL employee RLS leak';end if;
 begin perform public.search_catalog((select value from cat_ids where key='org'),'','','all',1);raise exception 'FAIL employee catalog search';exception when insufficient_privilege then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='owner_two'),true);
do $$begin
 if exists(select 1 from public.products where organization_id=(select value from cat_ids where key='org')) then raise exception 'FAIL tenant RLS leak';end if;
 begin perform public.catalog_stock((select value from cat_ids where key='org'),null,null);raise exception 'FAIL other tenant stock';exception when insufficient_privilege then null;end;
end$$;
-- Same SKU and barcode may be used in another tenant.
insert into cat_ids values('other_style',gen_random_uuid());
select public.save_catalog_style((select value from cat_ids where key='org_two'),(select value from cat_ids where key='other_style'),0,'Other shirt','',true,'Other tenant fixture');
select public.save_catalog_variant((select value from cat_ids where key='org_two'),(select value from cat_ids where key='other_style'),gen_random_uuid(),0,'SHIRT-S','001001','','',100,0,true,'Independent tenant identifiers');
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='owner'),true);
select public.save_catalog_variant((select value from cat_ids where key='org'),(select value from cat_ids where key='style'),(select value from cat_ids where key='variant_a'),1,'SHIRT-S','001001','S','Blue',270099,120025,false,'Update price and deactivate');
do $$declare org uuid:=(select value from cat_ids where key='org');style uuid:=(select value from cat_ids where key='style');begin
 begin perform public.save_catalog_variant(org,style,(select value from cat_ids where key='variant_a'),1,'SHIRT-S','001001','S','Blue',100,0,true,'Stale variant overwrite');raise exception 'FAIL stale variant edit';exception when check_violation then null;end;
 begin perform public.save_catalog_variant(org,style,gen_random_uuid(),0,'SHIRT-S','','XL','Blue',100,0,true,'Reuse inactive identifier');raise exception 'FAIL inactive SKU reuse';exception when unique_violation then null;end;
 if (select cost_paisa from public.product_costs where product_id=(select value from cat_ids where key='variant_a'))<>120025 then raise exception 'FAIL exact integer cost';end if;
 if (select sum((x->>'quantity')::int) from jsonb_array_elements(public.catalog_stock(org,null,style))x where x->>'variantId'=(select value::text from cat_ids where key='variant_a'))<>18 then raise exception 'FAIL stock changed with price/options';end if;
end$$;
select public.save_catalog_style((select value from cat_ids where key='org'),(select value from cat_ids where key='style'),1,'Renamed Linen Shirt','Summer',false,'Retain inactive style history');
do $$declare org uuid:=(select value from cat_ids where key='org');begin
 if (public.search_catalog(org,'Renamed','summer','inactive',1)->>'total')::integer<>1 then raise exception 'FAIL inactive/category edit';end if;
 begin perform public.save_catalog_style(org,(select value from cat_ids where key='style'),1,'Stale style','',true,'Stale style overwrite');raise exception 'FAIL stale style edit';exception when check_violation then null;end;
 if (select version from public.products where id=(select value from cat_ids where key='variant_a'))<>3 then raise exception 'FAIL variant stale guard after style rename';end if;
end$$;
reset role;
-- Pagination never silently loses records.
insert into public.product_styles(organization_id,name) select (select value from cat_ids where key='org'),'Pagination fixture '||lpad(i::text,2,'0') from generate_series(1,25)i;
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='owner'),true);
do $$declare a jsonb;b jsonb;begin
 a:=public.search_catalog((select value from cat_ids where key='org'),'Pagination fixture','','all',1);b:=public.search_catalog((select value from cat_ids where key='org'),'Pagination fixture','','all',2);
 if (a->>'total')::integer<>25 or jsonb_array_length(a->'rows')<>24 or jsonb_array_length(b->'rows')<>1 then raise exception 'FAIL catalog pagination';end if;
end$$;
reset role;
update public.subscriptions set expires_at=now()-interval '1 day',state='expired' where organization_id=(select value from cat_ids where key='org');
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='owner'),true);
do $$begin
 perform public.search_catalog((select value from cat_ids where key='org'),'','','all',1);
 begin perform public.save_catalog_style((select value from cat_ids where key='org'),gen_random_uuid(),0,'Expired create','',true,'Expired write fixture');raise exception 'FAIL expired catalog mutation';exception when insufficient_privilege then null;end;
end$$;
reset role;
update public.organizations set status='suspended' where id=(select value from cat_ids where key='org');
update public.subscriptions set state='active',expires_at=now()+interval '1 day' where organization_id=(select value from cat_ids where key='org');
delete from public.branch_grants where organization_id=(select value from cat_ids where key='org') and user_id=(select value from cat_ids where key='manager');
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='manager'),true);
do $$begin
 if exists(select 1 from public.products where organization_id=(select value from cat_ids where key='org')) then raise exception 'FAIL revoked manager catalog';end if;
 begin perform public.search_catalog((select value from cat_ids where key='org'),'','','all',1);raise exception 'FAIL revoked manager search';exception when insufficient_privilege then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='owner'),true);
do $$begin
 begin perform public.save_catalog_style((select value from cat_ids where key='org'),gen_random_uuid(),0,'Suspended create','',true,'Suspended write fixture');raise exception 'FAIL suspended mutation';exception when insufficient_privilege then null;end;
 if exists(select 1 from information_schema.columns where table_schema='public' and table_name='products' and column_name='cost_paisa') then raise exception 'FAIL cost on public product row';end if;
end$$;
reset role;
set local role anon;
do $$begin
 begin perform public.search_catalog((select value from cat_ids where key='org'),'','','all',1);raise exception 'FAIL anonymous catalog';exception when insufficient_privilege then null;end;
end$$;
reset role;
rollback;
select 'PASS INV-01 variants, identifiers, integer prices, independent branch stock, role/tenant/cost isolation, stale guards, retries, retained inactive history, pagination and expiry; all fixtures rolled back' as result;
