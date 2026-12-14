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
do $$declare o uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch');d date:=(clock_timestamp() at time zone 'Asia/Karachi')::date;r jsonb;begin
 perform public.save_inventory_setting(o,b,gen_random_uuid(),(select value from cat_ids where key='blank_variant'),16,null,0,'Dashboard alert threshold');
 r:=public.owner_dashboard(o,null,d,d);
 if r#>>'{financial,grossSalesPaisa}'<>'500' or r#>>'{financial,returnsPaisa}'<>'100' or r#>>'{financial,netSalesPaisa}'<>'400' or r#>>'{financial,netCogsPaisa}'<>'200' or r#>>'{financial,grossProfitPaisa}'<>'200' or r#>>'{financial,expensesPaisa}'<>'500' or r#>>'{financial,operatingEstimatePaisa}'<>'-300' or r#>>'{credit,outstandingPaisa}'<>'200' or r#>>'{lowStock,total}'<>'1' then raise exception 'FAIL dashboard source totals %',r;end if;
 if r->>'branchTotal'<>'2' or r#>>'{attendance,available}'<>'true' then raise exception 'FAIL branch or attendance %',r;end if;
 r:=public.owner_dashboard(o,b,d-1,d-1);if r#>>'{financial,netSalesPaisa}'<>'0' or r#>>'{financial,expensesPaisa}'<>'0' or r#>>'{credit,outstandingPaisa}'<>'200' then raise exception 'FAIL current vs period %',r;end if;
 r:=public.owner_dashboard(o,(select value from cat_ids where key='branch_two'),d,d);if r#>>'{financial,netSalesPaisa}'<>'0' or r#>>'{credit,outstandingPaisa}'<>'0' or r#>>'{lowStock,total}'<>'0' then raise exception 'FAIL branch isolation %',r;end if;
 r:=public.owner_dashboard_records(o,null,d,d,'net_sales',1);if r->>'total'<>'4' or r->>'amountPaisa'<>'400' then raise exception 'FAIL net sales drill %',r;end if;
 r:=public.owner_dashboard_records(o,null,d,d,'sales',1);if r->>'total'<>'3' or r->>'amountPaisa'<>'500' then raise exception 'FAIL invoice drill %',r;end if;
 r:=public.owner_dashboard_records(o,null,d,d,'returns',1);if r->>'amountPaisa'<>'-100' or r#>>'{rows,0,cogsPaisa}'<>'-50' then raise exception 'FAIL return drill %',r;end if;
 r:=public.owner_dashboard_records(o,null,d,d,'expenses',1);if r->>'total'<>'1' or r->>'amountPaisa'<>'500' then raise exception 'FAIL expense drill %',r;end if;
 r:=public.owner_dashboard_records(o,null,d-1,d-1,'expenses',1);if r->>'total'<>'2' or r->>'amountPaisa'<>'0' then raise exception 'FAIL reversal business date %',r;end if;
 perform public.post_sale_return(o,(select value from cat_ids where key='credit_sale'),gen_random_uuid(),jsonb_build_array(jsonb_build_object('saleLineId',(select id from public.sale_lines where sale_id=(select value from cat_ids where key='credit_sale')),'restock',0,'damaged',1,'discarded',0)),0,100,'none','','Damaged return dashboard fixture');
 r:=public.owner_dashboard(o,b,d,d);if r#>>'{financial,netSalesPaisa}'<>'300' or r#>>'{financial,netCogsPaisa}'<>'150' or r#>>'{financial,grossProfitPaisa}'<>'150' or r#>>'{financial,operatingEstimatePaisa}'<>'-350' or r#>>'{financial,returnWriteoffPaisa}'<>'50' or r#>>'{financial,afterWriteoffsPaisa}'<>'-400' or r#>>'{credit,outstandingPaisa}'<>'100' then raise exception 'FAIL original return cost / writeoff separation %',r;end if;
 r:=public.owner_dashboard_records(o,b,d-30,d-30,'credit',1);if r->>'amountPaisa'<>'100' or r->>'total'<>'1' then raise exception 'FAIL current credit drill %',r;end if;
 begin perform public.owner_dashboard(o,null,d-366,d);raise exception 'FAIL unbounded range';exception when invalid_parameter_value then null;end;
 begin perform public.owner_dashboard(o,null,d,d+1);raise exception 'FAIL future range';exception when invalid_parameter_value then null;end;
 begin perform public.owner_dashboard(o,(select value from cat_ids where key='foreign_branch'),d,d);raise exception 'FAIL foreign branch';exception when insufficient_privilege then null;end;
 begin perform inventory_private.dashboard_events(o,b,d,d);raise exception 'FAIL private cost aggregation';exception when insufficient_privilege then null;end;
end$$;
-- Reuse the complete effective attendance report and prove it matches the overview.
reset role;
insert into cat_ids values('employee',gen_random_uuid());
insert into public.employees(id,organization_id,employee_code,name,role,branch_id,join_date,status) values((select value from cat_ids where key='employee'),(select value from cat_ids where key='org'),'DASH-EMP','Dashboard fixture staff','employee',(select value from cat_ids where key='branch'),current_date-60,'active');
insert into public.attendance_sessions(id,organization_id,branch_id,employee_id,check_in_at,check_out_at) select gen_random_uuid(),(select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),(select value from cat_ids where key='employee'),((clock_timestamp() at time zone 'Asia/Karachi')::date-1)::timestamp at time zone 'Asia/Karachi',(((clock_timestamp() at time zone 'Asia/Karachi')::date-1)::timestamp at time zone 'Asia/Karachi')+interval '90 minutes';
set local role authenticated;
do $$declare o uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch');d date:=(clock_timestamp() at time zone 'Asia/Karachi')::date;r jsonb;begin
 r:=public.owner_dashboard(o,b,d-40,d);if r#>>'{attendance,recordedMinutes}'<>'90' or r#>>'{attendance,activeEmployees}'<>'1' then raise exception 'FAIL chunked attendance %',r;end if;
end$$;
-- Arbitrary large drill-down pages retain complete totals.
reset role;
insert into public.branch_expenses select gen_random_uuid(),(select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),'other',(clock_timestamp() at time zone 'Asia/Karachi')::date,1,'card','','Pagination fixture',(select value from cat_ids where key='owner'),clock_timestamp(),null from generate_series(1,25);
set local role authenticated;
do $$declare o uuid:=(select value from cat_ids where key='org');d date:=(clock_timestamp() at time zone 'Asia/Karachi')::date;r jsonb;begin
 r:=public.owner_dashboard_records(o,null,d,d,'expenses',2);if r->>'total'<>'26' or jsonb_array_length(r->'rows')<>6 or r->>'amountPaisa'<>'525' then raise exception 'FAIL paged total %',r;end if;
end$$;
-- Financial posting dates use local midnight; missing and estimated costs remain explicit.
reset role;
insert into cat_ids values('boundary_sale',gen_random_uuid()),('boundary_missing',gen_random_uuid()),('boundary_before',gen_random_uuid()),('boundary_line',gen_random_uuid()),('missing_line',gen_random_uuid());
insert into public.sales(id,organization_id,branch_id,idempotency_key,total_paisa,method,created_by,created_at,invoice_number,organization_name,branch_name,subtotal_paisa)
 select value,(select value from cat_ids where key='org'),(select value from cat_ids where key='branch_two'),value,100,'cash',(select value from cat_ids where key='owner'),case key when 'boundary_sale' then timestamp '2025-01-01 00:00' at time zone 'Asia/Karachi' when 'boundary_missing' then timestamp '2025-01-02 00:00' at time zone 'Asia/Karachi' else (timestamp '2025-01-01 00:00' at time zone 'Asia/Karachi')-interval '1 microsecond' end,'LEGACY-'||key,'Dashboard fixture','Other branch',100 from cat_ids where key in ('boundary_sale','boundary_missing','boundary_before');
insert into public.sale_lines(id,organization_id,sale_id,product_id,quantity,price_paisa,product_name,line_total_paisa)
 select (select value from cat_ids where key=case s.key when 'boundary_sale' then 'boundary_line' else 'missing_line' end),(select value from cat_ids where key='org'),s.value,(select value from cat_ids where key='blank_variant'),1,100,'Boundary fixture',100 from cat_ids s where s.key in ('boundary_sale','boundary_missing');
insert into inventory_private.sale_costs values((select value from cat_ids where key='boundary_line'),(select value from cat_ids where key='org'),(select value from cat_ids where key='boundary_sale'),(select value from cat_ids where key='blank_variant'),40,true);
update public.branches set archived_at=clock_timestamp() where id=(select value from cat_ids where key='branch_two');
update public.organizations set status='suspended' where id=(select value from cat_ids where key='org');
set local role authenticated;
do $$declare o uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch_two');r jsonb;begin
 r:=public.owner_dashboard(o,b,date '2025-01-01',date '2025-01-01');if r#>>'{financial,netSalesPaisa}'<>'100' or r#>>'{financial,grossProfitPaisa}'<>'60' or r#>>'{financial,estimatedCostEvents}'<>'1' or r#>>'{financial,legacyInvoices}'<>'1' then raise exception 'FAIL local midnight / legacy cost %',r;end if;
 r:=public.owner_dashboard(o,b,date '2025-01-02',date '2025-01-02');if r#>>'{financial,netSalesPaisa}'<>'100' or r#>>'{financial,grossProfitPaisa}' is not null or r#>>'{financial,missingCostEvents}'<>'1' then raise exception 'FAIL missing cost withheld %',r;end if;
end$$;
-- An assigned manager still cannot read financial/cost dashboards via either RPC.
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='manager'),true);
do $$declare o uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch');d date:=(clock_timestamp() at time zone 'Asia/Karachi')::date;begin
 begin perform public.owner_dashboard(o,b,d,d);raise exception 'FAIL manager margin';exception when insufficient_privilege then null;end;
 begin perform public.owner_dashboard_records(o,b,d,d,'sales',1);raise exception 'FAIL manager source costs';exception when insufficient_privilege then null;end;
end$$;
do $$declare u uuid;begin for u in select value from cat_ids where key in ('cashier','worker') loop perform set_config('request.jwt.claim.sub',u::text,true);begin perform public.owner_dashboard((select value from cat_ids where key='org'),null,current_date-1,current_date);raise exception 'FAIL staff margin';exception when insufficient_privilege then null;end;end loop;end$$;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='owner_two'),true);
do $$begin perform public.owner_dashboard((select value from cat_ids where key='org'),null,current_date-1,current_date);raise exception 'FAIL cross tenant owner';exception when insufficient_privilege then null;end$$;
reset role;set local role anon;
do $$begin perform public.owner_dashboard((select value from cat_ids where key='org'),null,current_date-1,current_date);raise exception 'FAIL anon';exception when insufficient_privilege then null;end$$;
reset role;rollback;
select 'PASS owner financial equations, return costs/writeoffs, branch and date scope, current credit, attendance and paged source reconciliation; fixtures rolled back' result;
