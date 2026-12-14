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

insert into cat_ids values('customer',gen_random_uuid()),('credit_sale',gen_random_uuid()),('cash_sale',gen_random_uuid()),('expense',gen_random_uuid()),('reversal',gen_random_uuid()),('count',gen_random_uuid());
select public.create_credit_customer((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),(select value from cat_ids where key='customer'),'Cash fixture buyer','CASH-001','Cash summary fixture');
select public.post_purchase_receipt((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),gen_random_uuid(),'Cash fixture supplier','CASH-STOCK',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='blank_variant'),'quantity',20,'unitCostPaisa',50)),'Cash fixture goods');
-- Cash tender 150 less change 50 produces exactly 100 in the drawer.
select public.finalize_checkout((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),(select value from cat_ids where key='cash_sale'),jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='blank_variant'),'quantity',1,'expectedPricePaisa',100,'expectedVersion',1)),0,'','cash',150,'','','');
select public.finalize_checkout((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),gen_random_uuid(),jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='blank_variant'),'quantity',1,'expectedPricePaisa',100,'expectedVersion',1)),0,'','card',100,'CARD','','');
select public.finalize_credit_checkout((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),(select value from cat_ids where key='credit_sale'),jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='blank_variant'),'quantity',3,'expectedPricePaisa',100,'expectedVersion',1)),0,'',(select value from cat_ids where key='customer'),50,'cash','','Credit summary fixture');
select public.collect_credit_payment((select value from cat_ids where key='org'),(select value from cat_ids where key='credit_sale'),gen_random_uuid(),30,'cash','','Cash collection fixture');
select public.collect_credit_payment((select value from cat_ids where key='org'),(select value from cat_ids where key='credit_sale'),gen_random_uuid(),20,'bank_transfer','','Bank collection fixture');
select public.post_sale_return((select value from cat_ids where key='org'),(select value from cat_ids where key='cash_sale'),gen_random_uuid(),jsonb_build_array(jsonb_build_object('saleLineId',(select id from public.sale_lines where sale_id=(select value from cat_ids where key='cash_sale')),'restock',1,'damaged',0,'discarded',0)),100,0,'cash','','Cash refund fixture');
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='manager'),true);
do $$declare o uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch');d date:=(clock_timestamp() at time zone 'Asia/Karachi')::date;r jsonb;old_revision text;begin
 perform public.post_branch_expense(o,b,(select value from cat_ids where key='expense'),'supplies',d-1,25,'cash','REC-1','Cash expense fixture');
 r:=public.post_branch_expense(o,b,(select value from cat_ids where key='expense'),'supplies',d-1,25,'cash','REC-1','Cash expense fixture');if not(r->>'replayed')::boolean then raise exception 'FAIL retry';end if;
 perform public.post_branch_expense(o,b,gen_random_uuid(),'rent',d,500,'bank_transfer','','Noncash expense fixture');
 r:=public.branch_finance(o,b,d);if r#>>'{cash,salesPaisa}'<>'150' or r#>>'{cash,collectionsPaisa}'<>'30' or r#>>'{cash,refundsPaisa}'<>'100' or r#>>'{cash,expensesPaisa}'<>'25' or r#>>'{cash,activityPaisa}'<>'55' or r->>'netExpensesPaisa'<>'500' then raise exception 'FAIL cash equation %',r;end if;
 old_revision:=r#>>'{cash,revision}';
 perform public.record_cash_count(o,b,(select value from cat_ids where key='count'),d,1000,1050,old_revision,'Five paisa shortage fixture');
 perform public.record_cash_count(o,b,(select value from cat_ids where key='count'),d,1000,1050,old_revision,'Five paisa shortage fixture');
 if(select expected_paisa<>1055 or difference_paisa<>-5 from public.cash_counts where id=(select value from cat_ids where key='count')) then raise exception 'FAIL count arithmetic';end if;
 begin perform public.record_cash_count(o,b,gen_random_uuid(),d,1000,1055,old_revision,'Stale count fixture');raise exception 'FAIL stale count';exception when check_violation then null;end;
 perform public.post_branch_expense(o,b,(select value from cat_ids where key='reversal'),'supplies',d-1,25,'cash','REC-1','Correct original cash expense',(select value from cat_ids where key='expense'));
 begin perform public.post_branch_expense(o,b,gen_random_uuid(),'supplies',d-1,25,'cash','REC-1','Duplicate reversal fixture',(select value from cat_ids where key='expense'));raise exception 'FAIL second reversal';exception when check_violation then null;end;
 r:=public.branch_finance(o,b,d);if r#>>'{cash,activityPaisa}'<>'80' or not(r->>'countStale')::boolean then raise exception 'FAIL reversal cash or stale snapshot %',r;end if;
 r:=public.branch_finance(o,b,d-1);if r->>'netExpensesPaisa'<>'0' or r->>'expenseTotal'<>'2' or r#>>'{cash,activityPaisa}'<>'0' then raise exception 'FAIL business date vs posting day %',r;end if;
 begin perform public.post_branch_expense(o,b,gen_random_uuid(),'other',d+1,1,'cash','','Future expense fixture');raise exception 'FAIL future date';exception when invalid_parameter_value then null;end;
 begin perform public.post_branch_expense(o,(select value from cat_ids where key='branch_two'),gen_random_uuid(),'other',d,1,'cash','','Unassigned branch fixture');raise exception 'FAIL unassigned branch';exception when insufficient_privilege then null;end;
 begin insert into public.cash_counts(id) values(gen_random_uuid());raise exception 'FAIL direct write';exception when insufficient_privilege then null;end;
end$$;
-- Cashier may review branch cash and count; expense details and writes stay manager/owner.
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='cashier'),true);
do $$declare o uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch');d date:=(clock_timestamp() at time zone 'Asia/Karachi')::date;r jsonb;begin
 r:=public.branch_finance(o,b,d);if r->>'canManage'<>'false' or r->'expenses'<>'[]'::jsonb or exists(select 1 from public.branch_expenses where organization_id=o) then raise exception 'FAIL cashier expense isolation';end if;
 perform public.record_cash_count(o,b,gen_random_uuid(),d,1000,1080,r#>>'{cash,revision}','Cashier count fixture');
 begin perform public.post_branch_expense(o,b,gen_random_uuid(),'other',d,1,'cash','','Cashier denied fixture');raise exception 'FAIL cashier write';exception when insufficient_privilege then null;end;
 begin perform public.branch_finance((select value from cat_ids where key='org_two'),b,d);raise exception 'FAIL other tenant';exception when insufficient_privilege then null;end;
 begin perform inventory_private.cash_activity(o,b,d);raise exception 'FAIL private cash';exception when insufficient_privilege then null;end;
end$$;
reset role;
do $$begin begin update public.branch_expenses set amount_paisa=1 where id=(select value from cat_ids where key='expense');raise exception 'FAIL immutable expense';exception when insufficient_privilege then null;end;begin delete from public.cash_counts where id=(select value from cat_ids where key='count');raise exception 'FAIL immutable count';exception when insufficient_privilege then null;end;end$$;
-- Posting-day boundaries are inclusive at local midnight, exclusive at the next midnight.
do $$declare o uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch_two');d date:=date '2025-01-01';a jsonb;begin
 insert into public.branch_expenses select gen_random_uuid(),o,b,'other',d,7,'cash','','Boundary fixture',(select value from cat_ids where key='owner'),v,null from(values(d::timestamp at time zone 'Asia/Karachi'),((d+1)::timestamp at time zone 'Asia/Karachi'),((d::timestamp at time zone 'Asia/Karachi')-interval '1 microsecond'))t(v);
 a:=inventory_private.cash_activity(o,b,d);if a->>'activityPaisa'<>'-7' or a->>'eventCount'<>'1' then raise exception 'FAIL local date boundaries %',a;end if;
end$$;
update public.branches set archived_at=now() where id=(select value from cat_ids where key='branch');
set local role authenticated;select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='owner'),true);
do $$declare o uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch');d date:=(clock_timestamp() at time zone 'Asia/Karachi')::date;r jsonb;begin
 r:=public.branch_finance(o,b,d);begin perform public.record_cash_count(o,b,gen_random_uuid(),d,0,0,r#>>'{cash,revision}','Archived count fixture');raise exception 'FAIL archived count';exception when insufficient_privilege then null;end;
end$$;
reset role;update public.branches set archived_at=null where id=(select value from cat_ids where key='branch');
update public.organizations set status='suspended' where id=(select value from cat_ids where key='org');
set local role authenticated;
do $$declare o uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch');d date:=(clock_timestamp() at time zone 'Asia/Karachi')::date;begin
 begin perform public.post_branch_expense(o,b,gen_random_uuid(),'other',d,1,'cash','','Suspended expense fixture');raise exception 'FAIL suspended expense';exception when insufficient_privilege then null;end;
end$$;
reset role;update public.organizations set status='active' where id=(select value from cat_ids where key='org');
update public.subscriptions set state='expired' where organization_id=(select value from cat_ids where key='org');
set local role authenticated;select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='owner'),true);
do $$declare o uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch');d date:=(clock_timestamp() at time zone 'Asia/Karachi')::date;begin
 perform public.branch_finance(o,b,d);
 begin perform public.post_branch_expense(o,b,gen_random_uuid(),'other',d,1,'cash','','Expired subscription fixture');raise exception 'FAIL expired';exception when insufficient_privilege then null;end;
end$$;
reset role;set local role anon;
do $$begin perform public.branch_finance((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),current_date);raise exception 'FAIL anon';exception when insufficient_privilege then null;end$$;
reset role;rollback;
select 'PASS cash sales/change, credit deposits/collections, refunds, expense reversal/date, count snapshots/retries and branch/role isolation; fixtures rolled back' result;
