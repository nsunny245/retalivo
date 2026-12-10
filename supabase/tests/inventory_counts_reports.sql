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

insert into cat_ids values('count',gen_random_uuid()),('approval',gen_random_uuid()),('pending',gen_random_uuid()),('reject',gen_random_uuid());
select public.post_purchase_receipt((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),gen_random_uuid(),'Count supplier','INIT',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',5,'unitCostPaisa',10001)),'Count initial goods');
select public.save_inventory_setting((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),gen_random_uuid(),(select value from cat_ids where key='variant_a'),5,null,0,'Set low stock threshold');
do $$declare o uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch');r jsonb;begin
 r:=public.inventory_position(o,b,'shirt-s',true,1,false);
 if (r->>'total')::int<>1 or r->'rows'->0->>'quantity'<>'5' or r->'rows'->0->>'valuePaisa'<>'50005' or not(r->'rows'->0->>'low')::boolean then raise exception 'FAIL low position %',r;end if;
 r:=public.preview_inventory_count(o,b,'[{"sku":"shirt-s","countedQuantity":"4"},{"sku":"SHIRT-S","countedQuantity":"3"},{"sku":"UNKNOWN","countedQuantity":"0"},{"sku":"shirt-m","countedQuantity":"-2"}]');
 if (r->>'valid')::boolean or jsonb_array_length(r->'rows')<>4 or r->'rows'->1->>'error' is null or r->'rows'->2->>'error' is null or r->'rows'->3->>'error' is null then raise exception 'FAIL preview row errors %',r;end if;
 if (public.stock_variant(o,b,(select value from cat_ids where key='variant_a'))->>'quantity')::int<>5 then raise exception 'FAIL preview changed stock';end if;
end$$;
-- Assigned manager may count immediately only when approval is not configured.
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='manager'),true);
do $$declare o uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch');r jsonb;items jsonb;c uuid:=(select value from cat_ids where key='count');begin
 r:=public.preview_inventory_count(o,b,'[{"sku":"shirt-s","countedQuantity":"4"}]')->'rows'->0;
 items:=jsonb_build_array(jsonb_build_object('variantId',r->>'variantId','expectedQuantity',(r->>'expectedQuantity')::bigint,'expectedSequence',r->>'expectedSequence','countedQuantity',4));
 perform public.submit_inventory_count(o,b,c,items,'Physical count one missing');
 perform public.submit_inventory_count(o,b,c,items,'Physical count one missing');
 if public.inventory_count_detail(o,c)->>'state'<>'approve' or (public.stock_variant(o,b,(select value from cat_ids where key='variant_a'))->>'quantity')::int<>4 then raise exception 'FAIL immediate manager count';end if;
 r:=public.inventory_position(o,b,'shirt-s',false,1,false);if r->'rows'->0 ? 'valuePaisa' or r->'rows'->0 ? 'estimated' then raise exception 'FAIL manager cost exposure';end if;
 begin perform public.save_inventory_setting(o,b,gen_random_uuid(),null,null,true,0,'Manager policy attempt');raise exception 'FAIL manager changed policy';exception when insufficient_privilege then null;end;
 begin perform public.submit_inventory_count(o,(select value from cat_ids where key='branch_two'),gen_random_uuid(),items,'Unassigned branch count');raise exception 'FAIL manager count scope';exception when insufficient_privilege then null;end;
 begin perform 1 from inventory_private.count_intents;raise exception 'FAIL private intent exposure';exception when insufficient_privilege then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='owner'),true);
select public.save_inventory_setting((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),(select value from cat_ids where key='approval'),null,null,true,0,'Require owner count approval');
select public.save_inventory_setting((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),(select value from cat_ids where key='approval'),null,null,true,0,'Require owner count approval');
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='manager'),true);
do $$declare o uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch');r jsonb;items jsonb;c uuid:=(select value from cat_ids where key='pending');begin
 r:=public.preview_inventory_count(o,b,'[{"sku":"shirt-s","countedQuantity":"2"}]')->'rows'->0;
 items:=jsonb_build_array(jsonb_build_object('variantId',r->>'variantId','expectedQuantity',4,'expectedSequence',r->>'expectedSequence','countedQuantity',2));
 perform public.submit_inventory_count(o,b,c,items,'Physical count two missing');
 if public.inventory_count_detail(o,c)->>'state'<>'pending' or (public.stock_variant(o,b,(select value from cat_ids where key='variant_a'))->>'quantity')::int<>4 then raise exception 'FAIL pending count changed stock';end if;
 begin perform public.decide_inventory_count(o,c,gen_random_uuid(),'approve','Manager approval bypass');raise exception 'FAIL manager self approval';exception when insufficient_privilege then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='owner'),true);
do $$declare o uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch');v uuid:=(select value from cat_ids where key='variant_a');begin
 begin perform public.post_manual_stock(o,b,gen_random_uuid(),'adjustment',jsonb_build_array(jsonb_build_object('variantId',v,'quantity',1,'expectedQuantity',4)),'Bypass approval fixture');raise exception 'FAIL legacy approval bypass';exception when insufficient_privilege then null;end;
end$$;
select public.decide_inventory_count((select value from cat_ids where key='org'),(select value from cat_ids where key='pending'),(select value from cat_ids where key='reject'),'approve','Owner verified physical count');
select public.decide_inventory_count((select value from cat_ids where key='org'),(select value from cat_ids where key='pending'),(select value from cat_ids where key='reject'),'approve','Owner verified physical count');
do $$declare o uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch');v uuid:=(select value from cat_ids where key='variant_a');r jsonb;items jsonb;c uuid:=gen_random_uuid();begin
 if (public.stock_variant(o,b,v)->>'quantity')::int<>2 or public.branch_stock_valuation(o,b,'shirt-s',1)->'rows'->0->>'valuePaisa'<>'20002' then raise exception 'FAIL approved quantity valuation';end if;
 begin perform public.decide_inventory_count(o,(select value from cat_ids where key='pending'),gen_random_uuid(),'approve','Duplicate owner approval');raise exception 'FAIL duplicate approval';exception when check_violation then null;end;
 r:=public.preview_inventory_count(o,b,'[{"sku":"shirt-s","countedQuantity":"2"}]')->'rows'->0;
 items:=jsonb_build_array(jsonb_build_object('variantId',v,'expectedQuantity',2,'expectedSequence',r->>'expectedSequence','countedQuantity',2));
 perform public.submit_inventory_count(o,b,c,items,'Matching quantity fixture');
 perform public.decide_inventory_count(o,c,gen_random_uuid(),'approve','Verified no variance fixture');
 if public.inventory_count_detail(o,c)->>'documentId' is not null then raise exception 'FAIL zero variance document';end if;
 -- ABA: quantity returns to 2 but the ledger reference changes.
 c:=gen_random_uuid();r:=public.preview_inventory_count(o,b,'[{"sku":"shirt-s","countedQuantity":"1"}]')->'rows'->0;
 items:=jsonb_build_array(jsonb_build_object('variantId',v,'expectedQuantity',2,'expectedSequence',r->>'expectedSequence','countedQuantity',1));
 perform public.submit_inventory_count(o,b,c,items,'Stale count snapshot fixture');
 perform public.save_inventory_setting(o,b,gen_random_uuid(),null,null,false,1,'Allow fixture movements');
 perform public.post_manual_stock(o,b,gen_random_uuid(),'adjustment',jsonb_build_array(jsonb_build_object('variantId',v,'quantity',1,'expectedQuantity',2)),'Intervening gain fixture');
 perform public.post_manual_stock(o,b,gen_random_uuid(),'adjustment',jsonb_build_array(jsonb_build_object('variantId',v,'quantity',-1,'expectedQuantity',3)),'Intervening loss fixture');
 perform public.save_inventory_setting(o,b,gen_random_uuid(),null,null,true,2,'Restore fixture approval');
 begin perform public.decide_inventory_count(o,c,gen_random_uuid(),'approve','Approve stale snapshot fixture');raise exception 'FAIL ABA stale approval';exception when check_violation then null;end;
 if public.inventory_count_detail(o,c)->>'state'<>'pending' then raise exception 'FAIL failed approval left decision';end if;
 perform public.decide_inventory_count(o,c,gen_random_uuid(),'reject','Reject stale count and recount');
 begin perform public.submit_inventory_count(o,b,gen_random_uuid(),items,'Stale import snapshot fixture');raise exception 'FAIL stale import accepted';exception when check_violation then null;end;
 r:=public.inventory_movement_report(o,b,(now() at time zone 'Asia/Karachi')::date,(now() at time zone 'Asia/Karachi')::date,'shirt-s',1,true)->'rows'->0;
 if r->>'opening'<>'0' or r->>'closing'<>'2' or not(r->>'reconciled')::boolean or (r->>'incoming')::bigint-(r->>'outgoing')::bigint<>2 then raise exception 'FAIL movement reconciliation %',r;end if;
 begin perform public.submit_inventory_count(o,b,gen_random_uuid(),jsonb_build_array(items->0,items->0),'Duplicate count items');raise exception 'FAIL duplicate count items';exception when invalid_parameter_value then null;end;
 begin update public.inventory_counts set reason='Changed fixture' where id=c;raise exception 'FAIL mutable count';exception when insufficient_privilege then null;end;
end$$;
-- A valid first line cannot survive a later invalid item in the same import.
do $$declare o uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch');r jsonb;items jsonb;bad uuid:=gen_random_uuid();c uuid:=gen_random_uuid();begin
 r:=public.preview_inventory_count(o,b,'[{"sku":"shirt-s","countedQuantity":"1"}]')->'rows'->0;
 items:=jsonb_build_array(jsonb_build_object('variantId',r->>'variantId','countedQuantity',1,'expectedQuantity',2,'expectedSequence',r->>'expectedSequence'),jsonb_build_object('variantId',bad,'countedQuantity',1,'expectedQuantity',0,'expectedSequence','0'));
 begin perform public.submit_inventory_count(o,b,c,items,'Invalid second import item');raise exception 'FAIL invalid import accepted';exception when insufficient_privilege then null;end;
 if exists(select 1 from public.inventory_counts where id=c) then raise exception 'FAIL invalid import left header';end if;
end$$;
-- All-branch availability/export is restricted to assigned branches for managers.
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='manager'),true);
do $$declare o uuid:=(select value from cat_ids where key='org');r jsonb;begin
 r:=public.inventory_position(o,null,'',false,1,true);
 if exists(select 1 from jsonb_array_elements(r->'rows')x where x->>'branchId'<>(select value::text from cat_ids where key='branch')) then raise exception 'FAIL all-branch manager leak';end if;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='owner'),true);
do $$declare o uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch');r jsonb;begin
 r:=public.inventory_movement_report(o,b,(now() at time zone 'Asia/Karachi')::date+1,(now() at time zone 'Asia/Karachi')::date+1,'shirt-s',1,true)->'rows'->0;
 if r->>'opening'<>'2' or r->>'closing'<>'2' or r->>'incoming'<>'0' or r->>'outgoing'<>'0' then raise exception 'FAIL historical opening close %',r;end if;
 begin perform public.save_inventory_setting(o,b,gen_random_uuid(),(select value from cat_ids where key='variant_a'),9,null,0,'Stale threshold version');raise exception 'FAIL stale setting';exception when check_violation then null;end;
end$$;
reset role;
update public.subscriptions set expires_at=now()-interval '1 day' where organization_id=(select value from cat_ids where key='org');
set local role authenticated;
do $$declare o uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch');r jsonb;items jsonb;begin
 r:=public.preview_inventory_count(o,b,'[{"sku":"shirt-s","countedQuantity":"1"}]')->'rows'->0;
 items:=jsonb_build_array(jsonb_build_object('variantId',r->>'variantId','countedQuantity',1,'expectedQuantity',2,'expectedSequence',r->>'expectedSequence'));
 begin perform public.submit_inventory_count(o,b,gen_random_uuid(),items,'Expired fixture count');raise exception 'FAIL expired count';exception when insufficient_privilege then null;end;
end$$;
reset role;
update public.subscriptions set expires_at=now()+interval '1 day' where organization_id=(select value from cat_ids where key='org');
update public.branches set archived_at=now() where id=(select value from cat_ids where key='branch');
set local role authenticated;
do $$begin
 perform public.inventory_position((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),'',false,1,true);
 begin perform public.save_inventory_setting((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),gen_random_uuid(),null,null,false,3,'Archived fixture policy');raise exception 'FAIL archived setting';exception when insufficient_privilege then null;end;
end$$;
reset role;
update public.branches set archived_at=null where id=(select value from cat_ids where key='branch');
update public.organizations set status='suspended' where id=(select value from cat_ids where key='org');
set local role authenticated;
do $$begin
 perform public.inventory_position((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),'',false,1,true);
 begin perform public.save_inventory_setting((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),gen_random_uuid(),null,null,false,3,'Suspended fixture policy');raise exception 'FAIL suspended setting';exception when insufficient_privilege then null;end;
end$$;
-- Remaining role/tenant and table write isolation.
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='cashier'),true);
do $$begin perform public.inventory_position((select value from cat_ids where key='org'),null,'',false,1,true);raise exception 'FAIL cashier export';exception when insufficient_privilege then null;end$$;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='owner_two'),true);
do $$begin perform public.inventory_count_detail((select value from cat_ids where key='org'),(select value from cat_ids where key='count'));raise exception 'FAIL cross tenant count';exception when insufficient_privilege then null;end$$;
reset role;set local role anon;
do $$begin perform public.inventory_movement_report((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),current_date,current_date,'',1,true);raise exception 'FAIL anonymous report';exception when insufficient_privilege then null;end$$;
reset role;
rollback;
select 'PASS INV-05 counts, approval, stale snapshots, import preview, role isolation and reconciliation; all fixtures rolled back' result;
