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

insert into cat_ids values('opening_doc',gen_random_uuid());
select public.post_manual_stock((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),(select value from cat_ids where key='opening_doc'),'opening',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',7,'expectedQuantity',0),jsonb_build_object('variantId',(select value from cat_ids where key='variant_b'),'quantity',3,'expectedQuantity',0)),'Fixture opening stock');
-- Equivalent line ordering must replay exactly once.
select public.post_manual_stock((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),(select value from cat_ids where key='opening_doc'),'opening',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_b'),'quantity',3,'expectedQuantity',0),jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',7,'expectedQuantity',0)),'Fixture opening stock');
do $$declare org uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch');v uuid:=(select value from cat_ids where key='variant_a');begin
 if (select count(*) from public.stock_movements where organization_id=org)<>2 or (select count(*) from public.stock_documents where organization_id=org)<>1 then raise exception 'FAIL opening retry';end if;
 begin perform public.post_manual_stock(org,b,(select value from cat_ids where key='opening_doc'),'opening',jsonb_build_array(jsonb_build_object('variantId',v,'quantity',8,'expectedQuantity',0)),'Changed opening retry');raise exception 'FAIL mismatched retry';exception when check_violation then null;end;
 begin perform public.post_manual_stock(org,b,gen_random_uuid(),'opening',jsonb_build_array(jsonb_build_object('variantId',v,'quantity',1,'expectedQuantity',7)),'Duplicate opening fixture');raise exception 'FAIL repeated opening';exception when check_violation then null;end;
 begin perform public.post_manual_stock(org,b,gen_random_uuid(),'adjustment',jsonb_build_array(jsonb_build_object('variantId',v,'quantity',-8,'expectedQuantity',7)),'Oversized deduction fixture');raise exception 'FAIL negative stock';exception when check_violation then null;end;
 begin perform public.post_manual_stock(org,b,gen_random_uuid(),'sale',jsonb_build_array(jsonb_build_object('variantId',v,'quantity',-1,'expectedQuantity',7)),'Spoofed financial operation');raise exception 'FAIL manual fake sale';exception when invalid_parameter_value then null;end;
 begin perform inventory_private.post_document(org,b,gen_random_uuid(),'sale','[]','Private core access',gen_random_uuid());raise exception 'FAIL private client execute';exception when insufficient_privilege then null;end;
end$$;
select public.post_manual_stock((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),gen_random_uuid(),'adjustment',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',-2,'expectedQuantity',7)),'Fixture damaged units');
do $$declare org uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch');v uuid:=(select value from cat_ids where key='variant_a');begin
 if (public.stock_variant(org,b,v)->>'quantity')::integer<>5 then raise exception 'FAIL adjusted balance';end if;
 begin perform public.post_manual_stock(org,b,gen_random_uuid(),'adjustment',jsonb_build_array(jsonb_build_object('variantId',v,'quantity',1,'expectedQuantity',7)),'Stale balance fixture');raise exception 'FAIL stale expected balance';exception when check_violation then null;end;
 begin perform public.post_manual_stock(org,b,gen_random_uuid(),'adjustment',jsonb_build_array(jsonb_build_object('variantId',v,'quantity',1,'expectedQuantity',5),jsonb_build_object('variantId',v,'quantity',1,'expectedQuantity',5)),'Duplicate line fixture');raise exception 'FAIL duplicated variant';exception when invalid_parameter_value then null;end;
end$$;
reset role;
-- Trusted upstream workflows call the private core in their financial/document transaction.
select inventory_private.post_document((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),gen_random_uuid(),'receipt',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',5)),'Fixture purchase receipt',gen_random_uuid());
select inventory_private.post_document((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),gen_random_uuid(),'sale',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',-3)),'Fixture sale deduction',gen_random_uuid());
select inventory_private.post_document((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),gen_random_uuid(),'return',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',1)),'Fixture returned units',gen_random_uuid());
select inventory_private.post_document((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),gen_random_uuid(),'transfer',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',-2)),'Fixture transfer dispatch',gen_random_uuid());
select inventory_private.post_document((select value from cat_ids where key='org'),(select value from cat_ids where key='branch_two'),gen_random_uuid(),'transfer',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',2)),'Fixture transfer receipt',gen_random_uuid());
do $$declare org uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch');v uuid:=(select value from cat_ids where key='variant_a');doc uuid:=gen_random_uuid();n integer;r jsonb;today date:=(clock_timestamp() at time zone 'Asia/Karachi')::date;begin
 if (public.stock_variant(org,b,v)->>'quantity')::integer<>6 or (public.stock_variant(org,(select value from cat_ids where key='branch_two'),v)->>'quantity')::integer<>2 then raise exception 'FAIL six-kind reconciliation';end if;
 select count(*) into n from public.stock_documents where organization_id=org;
 begin perform inventory_private.post_document(org,b,doc,'sale',jsonb_build_array(jsonb_build_object('variantId',v,'quantity',-1),jsonb_build_object('variantId',(select value from cat_ids where key='variant_b'),'quantity',-4)),'Atomic oversell fixture',gen_random_uuid());raise exception 'FAIL atomic oversell';exception when check_violation then null;end;
 if exists(select 1 from public.stock_documents where id=doc) or (select count(*) from public.stock_documents where organization_id=org)<>n or (public.stock_variant(org,b,v)->>'quantity')::integer<>6 then raise exception 'FAIL partial failed document';end if;
 begin insert into public.stock_movements(organization_id,branch_id,product_id,quantity,kind,reference) values(org,b,v,1,'adjustment',gen_random_uuid());raise exception 'FAIL unaudited privileged insert';exception when check_violation then null;end;
 begin update public.stock_movements set quantity=100 where organization_id=org;raise exception 'FAIL mutable ledger';exception when insufficient_privilege then null;end;
 begin delete from public.stock_documents where organization_id=org;raise exception 'FAIL mutable document';exception when insufficient_privilege then null;end;
 r:=public.stock_history(org,b,v,today,today,'sale',1);
 if (r->>'total')::integer<>1 or (r->>'opening')::integer<>0 or (r->>'closing')::integer<>6 or (r->>'current')::integer<>6 then raise exception 'FAIL history filters/reconciliation: %',r;end if;
 if (select count(distinct kind) from public.stock_movements where organization_id=org)<>6 then raise exception 'FAIL missing movement kind';end if;
 if exists(select 1 from public.stock_movements where organization_id=org and (balance_after is null or document_id is null or actor_id is null or sku_snapshot is null)) then raise exception 'FAIL movement audit snapshots';end if;
end$$;
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='manager'),true);
do $$declare org uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch');begin
 perform public.stock_overview(org,b,'',1);
 if (select count(*) from public.stock_documents where organization_id=org)<>6 then raise exception 'FAIL manager document branch scope';end if;
 begin perform public.stock_overview(org,(select value from cat_ids where key='branch_two'),'',1);raise exception 'FAIL manager other branch';exception when insufficient_privilege then null;end;
 begin perform public.post_manual_stock(org,b,gen_random_uuid(),'adjustment','[]','Manager write fixture');raise exception 'FAIL manager adjustment';exception when insufficient_privilege then null;end;
 begin insert into public.stock_movements(organization_id,branch_id,product_id,quantity,kind,reference) values(org,b,(select value from cat_ids where key='variant_a'),100,'adjustment',gen_random_uuid());raise exception 'FAIL direct client movement';exception when insufficient_privilege then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='cashier'),true);
do $$begin
 begin perform public.stock_overview((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),'',1);raise exception 'FAIL cashier ledger';exception when insufficient_privilege then null;end;
 if exists(select 1 from public.stock_documents) or exists(select 1 from public.stock_movements) then raise exception 'FAIL cashier audit leak';end if;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='owner_two'),true);
do $$begin
 begin perform public.stock_history((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),null,current_date,current_date,'',1);raise exception 'FAIL foreign tenant history';exception when insufficient_privilege then null;end;
end$$;
reset role;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='owner'),true);
do $$declare source uuid;org uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch');v uuid:=(select value from cat_ids where key='variant_a');a jsonb;c jsonb;day date:=(clock_timestamp() at time zone 'Asia/Karachi')::date;begin
 select source_id into source from public.stock_documents where organization_id=org and kind='receipt' limit 1;
 begin perform inventory_private.post_document(org,b,gen_random_uuid(),'receipt',jsonb_build_array(jsonb_build_object('variantId',v,'quantity',5)),'Duplicate source fixture',source);raise exception 'FAIL source double posting';exception when check_violation then null;end;
 for i in 1..52 loop perform inventory_private.post_document(org,b,gen_random_uuid(),'receipt',jsonb_build_array(jsonb_build_object('variantId',v,'quantity',1)),'Pagination receipt fixture',gen_random_uuid());end loop;
 a:=public.stock_history(org,b,v,day,day,'',1);c:=public.stock_history(org,b,v,day,day,'',2);
 if (a->>'total')::integer<>58 or jsonb_array_length(a->'rows')<>50 or jsonb_array_length(c->'rows')<>8 or (a->>'current')::integer<>58 then raise exception 'FAIL history pagination or reconciliation';end if;
 if exists(select 1 from jsonb_array_elements(a->'rows')x join jsonb_array_elements(c->'rows')y on x->>'id'=y->>'id') then raise exception 'FAIL repeated page records';end if;
end$$;
select public.save_catalog_style((select value from cat_ids where key='org'),(select value from cat_ids where key='style'),1,'Renamed stock product','Apparel',true,'Stock snapshot rename fixture');
select public.save_catalog_variant((select value from cat_ids where key='org'),(select value from cat_ids where key='style'),(select value from cat_ids where key='variant_a'),2,'RENAMED-S','001001','S','Blue',250050,100025,true,'Stock SKU rename fixture');
do $$begin
 if exists(select 1 from public.stock_movements where organization_id=(select value from cat_ids where key='org') and product_id=(select value from cat_ids where key='variant_a') and (product_name<>'Linen Shirt' or sku_snapshot<>'SHIRT-S')) then raise exception 'FAIL historical variant labels changed';end if;
 if (public.stock_variant((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),(select value from cat_ids where key='variant_a'))->>'quantity')::integer<>58 then raise exception 'FAIL stock identity after rename';end if;
end$$;
update public.subscriptions set state='expired',expires_at=now()-interval '1 day' where organization_id=(select value from cat_ids where key='org');
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='owner'),true);
do $$begin
 perform public.stock_overview((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),'',1);
 begin perform public.post_manual_stock((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),gen_random_uuid(),'adjustment',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',1,'expectedQuantity',6)),'Expired stock fixture');raise exception 'FAIL expired stock write';exception when insufficient_privilege then null;end;
end$$;
reset role;
update public.subscriptions set state='active',expires_at=now()+interval '1 day' where organization_id=(select value from cat_ids where key='org');
update public.branches set archived_at=now() where id=(select value from cat_ids where key='branch_two');
set local role authenticated;
do $$begin
 perform public.stock_overview((select value from cat_ids where key='org'),(select value from cat_ids where key='branch_two'),'',1);
 begin perform public.post_manual_stock((select value from cat_ids where key='org'),(select value from cat_ids where key='branch_two'),gen_random_uuid(),'adjustment',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',1,'expectedQuantity',2)),'Archived branch fixture');raise exception 'FAIL archived branch posting';exception when insufficient_privilege then null;end;
end$$;
reset role;
update public.organizations set status='suspended' where id=(select value from cat_ids where key='org');
set local role authenticated;
do $$begin
 begin perform public.post_manual_stock((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),gen_random_uuid(),'adjustment',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',1,'expectedQuantity',58)),'Suspended org fixture');raise exception 'FAIL suspended stock posting';exception when insufficient_privilege then null;end;
end$$;
reset role;
set local role anon;
do $$begin
 begin perform public.stock_overview((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),'',1);raise exception 'FAIL anonymous stock RPC';exception when insufficient_privilege then null;end;
end$$;
reset role;
rollback;
select 'PASS INV-02 six kinds, reconciliation, immutable history, idempotency, atomic oversell rollback, snapshots, branch/role/tenant isolation and expiry; fixtures rolled back' as result;
