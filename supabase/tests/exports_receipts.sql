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

reset role;insert into cat_ids select 'foreign_branch',id from public.branches where organization_id=(select value from cat_ids where key='org_two') limit 1;set local role authenticated;select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='owner'),true);
do $$declare o uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch');d date:=(clock_timestamp() at time zone 'Asia/Karachi')::date;r jsonb;t jsonb;ret uuid;before_count bigint;begin
 r:=public.operational_report(o,b,'sales',d,d);if r->>'total'<>'4' or r#>>'{totals,netSalesPaisa}'<>'400' or r#>>'{totals,cogsPaisa}'<>'200' or not(r->>'owner')::boolean then raise exception 'FAIL complete sales %',r;end if;
 r:=public.operational_report(o,b,'sales',d,d,'','cash');if r->>'total'<>'2' or r#>>'{totals,netSalesPaisa}'<>'0' then raise exception 'FAIL payment/refund filter %',r;end if;
 r:=public.operational_report(o,b,'expenses',d,d);if r->>'total'<>'1' or r#>>'{totals,expensesPaisa}'<>'500' then raise exception 'FAIL expense report %',r;end if;
 r:=public.operational_report(o,b,'expenses',d-1,d-1,'','cash','supplies');if r->>'total'<>'2' or r#>>'{totals,expensesPaisa}'<>'0' then raise exception 'FAIL expense business dates %',r;end if;
 r:=public.operational_report(o,b,'balances',d-30,d-30);if r->>'total'<>'1' or r#>>'{totals,outstandingPaisa}'<>'200' or r#>>'{totals,netPaisa}'<>'300' or r#>>'{totals,paidPaisa}'<>'100' or r->>'current'<>'true' then raise exception 'FAIL current balance reconciliation %',r;end if;
 r:=public.operational_report(o,b,'balances',d,d,'not a customer');if r->>'total'<>'0' or r#>>'{totals,outstandingPaisa}'<>'0' then raise exception 'FAIL balance search %',r;end if;
 r:=public.operational_report(o,b,'inventory',d,d);if r->>'total'<>'3' or r#>>'{totals,onHandUnits}'<>'16' or r#>>'{totals,valuePaisa}'<>'800' then raise exception 'FAIL inventory full report %',r;end if;
 r:=public.operational_report(o,b,'attendance',d,d);if r->>'total'<>'0' or r#>>'{totals,recordedMinutes}'<>'0' then raise exception 'FAIL empty attendance %',r;end if;
 select id into ret from public.sale_returns where organization_id=o and sale_id=(select value from cat_ids where key='cash_sale');
 select count(*) into before_count from public.stock_movements where organization_id=o;
 r:=public.return_receipt(o,ret);t:=public.return_receipt(o,ret);if r<>t or r->>'refundPaisa'<>'100' or r->>'creditPaisa'<>'0' or r#>>'{lines,0,restock}'<>'1' or r::text like '%costPaisa%' or(select count(*) from public.stock_movements where organization_id=o)<>before_count then raise exception 'FAIL safe repeated return receipt %',r;end if;
 begin perform public.operational_report(o,(select value from cat_ids where key='foreign_branch'),'sales',d,d);raise exception 'FAIL foreign branch';exception when insufficient_privilege then null;end;
 begin perform public.operational_report(o,b,'attendance',d-31,d);raise exception 'FAIL attendance range';exception when invalid_parameter_value then null;end;
 begin perform public.operational_report(o,b,'inventory',d,d,'','cash');raise exception 'FAIL irrelevant filter';exception when invalid_parameter_value then null;end;
end$$;
-- Seed real activity in a branch outside the manager/cashier grant.
select public.post_purchase_receipt((select value from cat_ids where key='org'),(select value from cat_ids where key='branch_two'),gen_random_uuid(),'Unassigned fixture supplier','UNASSIGNED',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='blank_variant'),'quantity',2,'unitCostPaisa',50)),'Unassigned report stock');
insert into cat_ids values('unassigned_customer',gen_random_uuid()),('unassigned_sale',gen_random_uuid());
select public.create_credit_customer((select value from cat_ids where key='org'),(select value from cat_ids where key='branch_two'),(select value from cat_ids where key='unassigned_customer'),'Unassigned buyer','UNASSIGNED','Unassigned credit customer');
select public.finalize_credit_checkout((select value from cat_ids where key='org'),(select value from cat_ids where key='branch_two'),(select value from cat_ids where key='unassigned_sale'),jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='blank_variant'),'quantity',1,'expectedPricePaisa',100,'expectedVersion',1)),0,'',(select value from cat_ids where key='unassigned_customer'),0,'cash','','Unassigned credit fixture');
select public.post_branch_expense((select value from cat_ids where key='org'),(select value from cat_ids where key='branch_two'),gen_random_uuid(),'other',(clock_timestamp() at time zone 'Asia/Karachi')::date,123,'cash','','Unassigned expense fixture');
-- Assigned manager can export without costs; all-authorized scope never includes an unassigned branch.
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='manager'),true);
do $$declare o uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch');d date:=(clock_timestamp() at time zone 'Asia/Karachi')::date;r jsonb;begin
 r:=public.operational_report(o,null,'sales',d,d);if r->>'total'<>'4' or r->>'owner'<>'false' or r::text like '%cogsPaisa%' or r::text like '%writeoffPaisa%' or r::text like '%estimatedCost%' then raise exception 'FAIL manager cost fields %',r;end if;
 r:=public.operational_report(o,null,'inventory',d,d);if r::text like '%valuePaisa%' or exists(select 1 from jsonb_array_elements(r->'rows')x where x->>'branchId'<>(select value::text from cat_ids where key='branch')) then raise exception 'FAIL manager inventory scope %',r;end if;
 r:=public.operational_report(o,null,'expenses',d,d);if r#>>'{totals,expensesPaisa}'<>'500' then raise exception 'FAIL manager expense';end if;
 r:=public.operational_report(o,null,'balances',d,d);if r#>>'{totals,outstandingPaisa}'<>'200' then raise exception 'FAIL manager balances';end if;
 begin perform public.operational_report(o,(select value from cat_ids where key='branch_two'),'expenses',d,d);raise exception 'FAIL unassigned branch';exception when insufficient_privilege then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='cashier'),true);
do $$declare o uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch');d date:=(clock_timestamp() at time zone 'Asia/Karachi')::date;r jsonb;k text;begin
 r:=public.operational_report(o,null,'sales',d,d);if r::text like '%cogsPaisa%' or r->>'total'<>'4' then raise exception 'FAIL cashier sales';end if;
 perform public.return_receipt(o,(select id from public.sale_returns where organization_id=o limit 1));
 foreach k in array array['inventory','attendance','expenses','balances'] loop begin perform public.operational_report(o,b,k,d,d);raise exception 'FAIL cashier restricted report %',k;exception when insufficient_privilege then null;end;end loop;
end$$;
reset role;
-- Full export has more than one preview page, but totals use all rows.
insert into public.branch_expenses select gen_random_uuid(),(select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),'other',(clock_timestamp() at time zone 'Asia/Karachi')::date,1,'card','','=HYPERLINK fixture',(select value from cat_ids where key='owner'),clock_timestamp(),null from generate_series(1,60);
update public.subscriptions set state='expired' where organization_id=(select value from cat_ids where key='org');
update public.branches set archived_at=now() where id=(select value from cat_ids where key='branch');
set local role authenticated;select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='owner'),true);
do $$declare o uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch');d date:=(clock_timestamp() at time zone 'Asia/Karachi')::date;r jsonb;begin
 r:=public.operational_report(o,b,'expenses',d,d);if r->>'total'<>'61' or jsonb_array_length(r->'rows')<>61 or r#>>'{totals,expensesPaisa}'<>'560' then raise exception 'FAIL full rows expired archived reads %',r;end if;
end$$;
reset role;
insert into public.branch_expenses select gen_random_uuid(),(select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),'other',(clock_timestamp() at time zone 'Asia/Karachi')::date,1,'card','','Export cap fixture',(select value from cat_ids where key='owner'),clock_timestamp(),null from generate_series(1,4940);
set local role authenticated;
do $$begin perform public.operational_report((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),'expenses',(clock_timestamp() at time zone 'Asia/Karachi')::date,(clock_timestamp() at time zone 'Asia/Karachi')::date);raise exception 'FAIL silently truncated export';exception when invalid_parameter_value then null;end$$;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='owner_two'),true);
do $$begin perform public.operational_report((select value from cat_ids where key='org'),null,'sales',current_date-1,current_date);raise exception 'FAIL other tenant';exception when insufficient_privilege then null;end$$;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='worker'),true);
do $$begin perform public.operational_report((select value from cat_ids where key='org'),null,'sales',current_date-1,current_date);raise exception 'FAIL employee export';exception when insufficient_privilege then null;end$$;
reset role;set local role anon;
do $$begin perform public.operational_report((select value from cat_ids where key='org'),null,'sales',current_date-1,current_date);raise exception 'FAIL anon export';exception when insufficient_privilege then null;end$$;
reset role;rollback;
select 'PASS complete filtered exports, exact totals, bounded no-truncation, role/cost isolation and immutable linked return receipts; fixtures rolled back' result;
