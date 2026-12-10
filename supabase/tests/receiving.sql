-- Synthetic rollback-only INV-03 acceptance fixtures. No passwords or real stock are created.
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

insert into cat_ids values('receipt_one',gen_random_uuid()),('receipt_two',gen_random_uuid());
select public.post_purchase_receipt((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),(select value from cat_ids where key='receipt_one'),'Supplier fixture','DEL-001',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',3,'unitCostPaisa',10000),jsonb_build_object('variantId',(select value from cat_ids where key='variant_b'),'quantity',2,'unitCostPaisa',20000)),'First supplier delivery');
select public.post_purchase_receipt((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),(select value from cat_ids where key='receipt_one'),'Supplier fixture','DEL-001',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_b'),'quantity',2,'unitCostPaisa',20000),jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',3,'unitCostPaisa',10000)),'First supplier delivery');
select public.post_purchase_receipt((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),(select value from cat_ids where key='receipt_two'),'Supplier fixture','DEL-002',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',1,'unitCostPaisa',20000)),'Second supplier delivery');
do $$declare org uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch');v uuid:=(select value from cat_ids where key='variant_a');r jsonb;begin
 if (select count(*) from public.purchase_receipts where organization_id=org)<>2 or (select count(*) from public.stock_documents where organization_id=org and kind='receipt')<>2 then raise exception 'FAIL repeated receipt posted twice';end if;
 if (public.stock_variant(org,b,v)->>'quantity')::integer<>4 then raise exception 'FAIL receipt stock';end if;
 r:=public.purchase_receipt_detail(org,(select value from cat_ids where key='receipt_one'));
 if r->>'totalCostPaisa'<>'70000' or jsonb_array_length(r->'lines')<>2 then raise exception 'FAIL exact receipt cost: %',r;end if;
 r:=public.branch_stock_valuation(org,b,'SHIRT-S',1)->'rows'->0;
 if r->>'valuePaisa'<>'50000' or r->>'averageCostPaisa'<>'12500' or (r->>'estimated')::boolean then raise exception 'FAIL moving average: %',r;end if;
 begin perform public.post_purchase_receipt(org,b,(select value from cat_ids where key='receipt_one'),'Supplier fixture','DEL-001',jsonb_build_array(jsonb_build_object('variantId',v,'quantity',9,'unitCostPaisa',1)),'Changed retry fixture');raise exception 'FAIL changed receipt retry';exception when check_violation then null;end;
 begin perform public.post_purchase_receipt(org,(select value from cat_ids where key='branch_two'),gen_random_uuid(),' supplier FIXTURE ','del-001',jsonb_build_array(jsonb_build_object('variantId',v,'quantity',1,'unitCostPaisa',1)),'Duplicate invoice fixture');raise exception 'FAIL supplier ref duplicate across branches';exception when unique_violation then null;end;
 begin perform public.post_purchase_receipt(org,b,gen_random_uuid(),'Supplier fixture','DUP-LINES',jsonb_build_array(jsonb_build_object('variantId',v,'quantity',1,'unitCostPaisa',1),jsonb_build_object('variantId',v,'quantity',1,'unitCostPaisa',1)),'Duplicate line fixture');raise exception 'FAIL duplicate receipt line';exception when invalid_parameter_value then null;end;
 begin insert into public.purchase_receipts(id,organization_id,branch_id,supplier_name,reason,actor_id,branch_name,posted_at) values(gen_random_uuid(),org,b,'Spoofed receipt','Direct insert fixture',auth.uid(),'Main',now());raise exception 'FAIL direct receipt insert';exception when insufficient_privilege then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='manager'),true);
do $$declare org uuid:=(select value from cat_ids where key='org');r jsonb;begin
 r:=public.list_purchase_receipts(org,(select value from cat_ids where key='branch'),'DEL-001',1);
 if (r->>'total')::integer<>1 or (r->'rows'->0)?'totalCostPaisa' then raise exception 'FAIL manager list cost isolation';end if;
 r:=public.purchase_receipt_detail(org,(select value from cat_ids where key='receipt_one'));
 if r?'totalCostPaisa' or exists(select 1 from jsonb_array_elements(r->'lines')x where x?'unitCostPaisa' or x?'lineTotalPaisa' or x?'valueAfterPaisa') then raise exception 'FAIL manager receipt costs';end if;
 begin perform public.branch_stock_valuation(org,(select value from cat_ids where key='branch'),'',1);raise exception 'FAIL manager valuation';exception when insufficient_privilege then null;end;
 begin perform 1 from inventory_private.receipt_costs;raise exception 'FAIL private receipt cost table';exception when insufficient_privilege then null;end;
 begin perform public.post_purchase_receipt(org,(select value from cat_ids where key='branch'),gen_random_uuid(),'Manager fixture','',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',1,'unitCostPaisa',1)),'Manager cost post');raise exception 'FAIL manager receiving mutation';exception when insufficient_privilege then null;end;
 begin perform public.list_purchase_receipts(org,(select value from cat_ids where key='branch_two'),'',1);raise exception 'FAIL manager other branch';exception when insufficient_privilege then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='cashier'),true);
do $$begin
 if exists(select 1 from public.purchase_receipts) or exists(select 1 from public.purchase_receipt_lines) then raise exception 'FAIL cashier receipt RLS';end if;
 begin perform public.purchase_receipt_detail((select value from cat_ids where key='org'),(select value from cat_ids where key='receipt_one'));raise exception 'FAIL cashier receipt API';exception when insufficient_privilege then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='owner_two'),true);
do $$begin
 begin perform public.purchase_receipt_detail((select value from cat_ids where key='org'),(select value from cat_ids where key='receipt_one'));raise exception 'FAIL tenant receipt';exception when insufficient_privilege then null;end;
 begin perform public.post_purchase_receipt((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),gen_random_uuid(),'Other tenant fixture','',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',1,'unitCostPaisa',1)),'Other tenant post');raise exception 'FAIL tenant receive';exception when insufficient_privilege then null;end;
end$$;
reset role;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='owner'),true);
-- Failed item validation must roll back the receipt header, protected costs, stock and value.
update public.products set active=false where id=(select value from cat_ids where key='variant_b');
do $$declare org uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch');v uuid:=(select value from cat_ids where key='variant_a');doc uuid:=gen_random_uuid();begin
 begin perform public.post_purchase_receipt(org,b,doc,'Bad delivery fixture','FAIL-ATOMIC',jsonb_build_array(jsonb_build_object('variantId',v,'quantity',1,'unitCostPaisa',10000),jsonb_build_object('variantId',(select value from cat_ids where key='variant_b'),'quantity',1,'unitCostPaisa',1)),'Inactive item fixture');raise exception 'FAIL inactive receiving';exception when check_violation then null;end;
 if exists(select 1 from public.purchase_receipts where id=doc) or exists(select 1 from inventory_private.receipt_costs where receipt_id=doc) or exists(select 1 from public.stock_documents where id=doc) or (public.stock_variant(org,b,v)->>'quantity')::integer<>4 or (select value_paisa from inventory_private.stock_values where organization_id=org and branch_id=b and product_id=v)<>50000 then raise exception 'FAIL partial receipt/valuation write';end if;
 begin update public.purchase_receipt_lines set quantity=100 where organization_id=org;raise exception 'FAIL mutable receipt lines';exception when insufficient_privilege then null;end;
 begin update inventory_private.valuation_events set value_after_paisa=0;raise exception 'FAIL mutable valuation events';exception when insufficient_privilege then null;end;
end$$;
-- Weighted-average deductions round to paisa; full depletion consumes the exact remainder.
select inventory_private.post_document((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),gen_random_uuid(),'sale',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',-3)),'Weighted sale fixture',gen_random_uuid());
do $$begin if (select value_paisa from inventory_private.stock_values where product_id=(select value from cat_ids where key='variant_a') and branch_id=(select value from cat_ids where key='branch'))<>12500 then raise exception 'FAIL weighted cost deduction';end if;end$$;
select inventory_private.post_document((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),gen_random_uuid(),'sale',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',-1)),'Full depletion fixture',gen_random_uuid());
do $$begin if (select value_paisa from inventory_private.stock_values where product_id=(select value from cat_ids where key='variant_a') and branch_id=(select value from cat_ids where key='branch'))<>0 then raise exception 'FAIL depleted carrying value';end if;end$$;
set local role authenticated;
select public.post_purchase_receipt((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),gen_random_uuid(),'Free sample fixture','',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',1,'unitCostPaisa',0)),'Zero cost sample');
reset role;
-- Catalog cost is a reference, never silently overwritten by a supplier price.
do $$begin if (select cost_paisa from public.product_costs where product_id=(select value from cat_ids where key='variant_a'))<>100025 then raise exception 'FAIL catalog cost overwritten';end if;end$$;
-- Fractional moving averages round half-up; zero stock has no residual value.
select public.post_purchase_receipt((select value from cat_ids where key='org'),(select value from cat_ids where key='branch_two'),gen_random_uuid(),'Rounding supplier','ROUND-1',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',2,'unitCostPaisa',1)),'Rounding delivery one');
select public.post_purchase_receipt((select value from cat_ids where key='org'),(select value from cat_ids where key='branch_two'),gen_random_uuid(),'Rounding supplier','ROUND-2',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',1,'unitCostPaisa',2)),'Rounding delivery two');
select inventory_private.post_document((select value from cat_ids where key='org'),(select value from cat_ids where key='branch_two'),gen_random_uuid(),'sale',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',-1)),'Rounding sale one',gen_random_uuid());
select inventory_private.post_document((select value from cat_ids where key='org'),(select value from cat_ids where key='branch_two'),gen_random_uuid(),'sale',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',-1)),'Rounding sale two',gen_random_uuid());
do $$declare r jsonb;begin
 if (select value_paisa from inventory_private.stock_values where product_id=(select value from cat_ids where key='variant_a') and branch_id=(select value from cat_ids where key='branch_two'))<>1 then raise exception 'FAIL half-up cost rounding';end if;
 for i in 1..21 loop perform public.post_purchase_receipt((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),gen_random_uuid(),'Pagination supplier','PAGE-'||i,jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='blank_variant'),'quantity',1,'unitCostPaisa',0)),'Pagination delivery fixture');end loop;
 r:=public.list_purchase_receipts((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),'Pagination supplier',1);
 if (r->>'total')::integer<>21 or jsonb_array_length(r->'rows')<>20 or jsonb_array_length(public.list_purchase_receipts((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),'Pagination supplier',2)->'rows')<>1 then raise exception 'FAIL receipt pagination';end if;
end$$;
update public.subscriptions set state='expired',expires_at=now()-interval '1 day' where organization_id=(select value from cat_ids where key='org');
set local role authenticated;
do $$begin
 perform public.purchase_receipt_detail((select value from cat_ids where key='org'),(select value from cat_ids where key='receipt_one'));
 begin perform public.post_purchase_receipt((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),gen_random_uuid(),'Expired fixture','',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',1,'unitCostPaisa',1)),'Expired receive fixture');raise exception 'FAIL expired receipt mutation';exception when insufficient_privilege then null;end;
end$$;
reset role;
update public.subscriptions set state='active',expires_at=now()+interval '1 day' where organization_id=(select value from cat_ids where key='org');
update public.branches set archived_at=now() where id=(select value from cat_ids where key='branch_two');
set local role authenticated;
do $$begin
 perform public.list_purchase_receipts((select value from cat_ids where key='org'),(select value from cat_ids where key='branch_two'),'',1);
 begin perform public.post_purchase_receipt((select value from cat_ids where key='org'),(select value from cat_ids where key='branch_two'),gen_random_uuid(),'Archived fixture','',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',1,'unitCostPaisa',1)),'Archived receive fixture');raise exception 'FAIL archived branch receiving';exception when insufficient_privilege then null;end;
end$$;
reset role;
update public.organizations set status='suspended' where id=(select value from cat_ids where key='org');
set local role authenticated;
do $$begin
 begin perform public.post_purchase_receipt((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),gen_random_uuid(),'Suspended fixture','',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',1,'unitCostPaisa',1)),'Suspended receive fixture');raise exception 'FAIL suspended receiving';exception when insufficient_privilege then null;end;
end$$;
reset role;
set local role anon;
do $$begin
 begin perform public.list_purchase_receipts((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),'',1);raise exception 'FAIL anonymous receipt';exception when insufficient_privilege then null;end;
end$$;
reset role;
rollback;
select 'PASS INV-03 receipt retries, supplier reference uniqueness, atomic stock/valuation, weighted costs, zero-cost receipts, immutability and cost/branch/tenant/role isolation; fixtures rolled back' as result;
