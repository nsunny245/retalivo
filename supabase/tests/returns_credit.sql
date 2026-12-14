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

insert into cat_ids values('customer',gen_random_uuid()),('credit_sale',gen_random_uuid()),('return_one',gen_random_uuid()),('return_two',gen_random_uuid()),('return_three',gen_random_uuid()),('payment',gen_random_uuid());
select public.create_credit_customer((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),(select value from cat_ids where key='customer'),'Synthetic credit buyer','BUY-001','Create fixture customer');
select public.create_credit_customer((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),(select value from cat_ids where key='customer'),'Synthetic credit buyer','BUY-001','Create fixture customer');
select public.post_purchase_receipt((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),gen_random_uuid(),'Credit supplier','INIT',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='blank_variant'),'quantity',6,'unitCostPaisa',101)),'Initial credit return goods');
select public.finalize_credit_checkout((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),(select value from cat_ids where key='credit_sale'),jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='blank_variant'),'quantity',3,'expectedPricePaisa',100,'expectedVersion',1)),1,'One paisa discount fixture',(select value from cat_ids where key='customer'),150,'cash','DEPOSIT-001','Customer credit agreed fixture');
select public.finalize_credit_checkout((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),(select value from cat_ids where key='credit_sale'),jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='blank_variant'),'quantity',3,'expectedPricePaisa',100,'expectedVersion',1)),1,'One paisa discount fixture',(select value from cat_ids where key='customer'),150,'cash','DEPOSIT-001','Customer credit agreed fixture');
insert into cat_ids select 'line',id from public.sale_lines where sale_id=(select value from cat_ids where key='credit_sale');
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='manager'),true);
do $$declare o uuid:=(select value from cat_ids where key='org');s uuid:=(select value from cat_ids where key='credit_sale');l uuid:=(select value from cat_ids where key='line');q jsonb;a jsonb;begin
 a:=public.sale_account(o,s);if a->>'netPaisa'<>'299' or a->>'paidPaisa'<>'150' or a->>'outstandingPaisa'<>'149' or not(a->>'reconciled')::boolean then raise exception 'FAIL initial credit account %',a;end if;
 q:=public.quote_sale_return(o,s,jsonb_build_array(jsonb_build_object('saleLineId',l,'restock',1,'damaged',0,'discarded',0)));
 if q->>'returnPaisa'<>'100' or q->>'creditAppliedPaisa'<>'100' or q->>'refundPaisa'<>'0' or q->'lines'->0 ? 'costPaisa' then raise exception 'FAIL quote %',q;end if;
 perform public.post_sale_return(o,s,(select value from cat_ids where key='return_one'),jsonb_build_array(jsonb_build_object('saleLineId',l,'restock',1,'damaged',0,'discarded',0)),0,100,'none','','First partial return to stock');
 perform public.post_sale_return(o,s,(select value from cat_ids where key='return_one'),jsonb_build_array(jsonb_build_object('saleLineId',l,'restock',1,'damaged',0,'discarded',0)),0,100,'none','','First partial return to stock');
 a:=public.sale_account(o,s);if a->>'outstandingPaisa'<>'49' or a->>'paidPaisa'<>'150' then raise exception 'FAIL return reduced unpaid balance %',a;end if;
 perform public.collect_credit_payment(o,s,(select value from cat_ids where key='payment'),20,'bank_transfer','PAY-001','Partial external payment received');
 perform public.collect_credit_payment(o,s,(select value from cat_ids where key='payment'),20,'bank_transfer','PAY-001','Partial external payment received');
 begin perform public.collect_credit_payment(o,s,gen_random_uuid(),20,'bank_transfer','PAY-001','Duplicate external payment');raise exception 'FAIL duplicate payment reference';exception when unique_violation then null;end;
 begin perform public.collect_credit_payment(o,s,gen_random_uuid(),30,'cash','','Too much cash fixture');raise exception 'FAIL excess collection';exception when check_violation then null;end;
 perform public.collect_credit_payment(o,s,gen_random_uuid(),29,'cash','','Remaining cash received fixture');
 a:=public.sale_account(o,s);if a->>'paidPaisa'<>'199' or a->>'outstandingPaisa'<>'0' then raise exception 'FAIL payment balance %',a;end if;
 perform public.post_sale_return(o,s,(select value from cat_ids where key='return_two'),jsonb_build_array(jsonb_build_object('saleLineId',l,'restock',0,'damaged',1,'discarded',0)),99,0,'cash','RF-001','Second partial returned damaged');
 perform public.post_sale_return(o,s,(select value from cat_ids where key='return_three'),jsonb_build_array(jsonb_build_object('saleLineId',l,'restock',1,'damaged',0,'discarded',0)),100,0,'bank_transfer','RF-002','Final partial original cost return');
 a:=public.sale_account(o,s);if a->>'returnedPaisa'<>'299' or a->>'netPaisa'<>'0' or a->>'paidPaisa'<>'0' or a->>'outstandingPaisa'<>'0' or not(a->>'reconciled')::boolean then raise exception 'FAIL full return rounding %',a;end if;
 begin perform public.quote_sale_return(o,s,jsonb_build_array(jsonb_build_object('saleLineId',l,'restock',1,'damaged',0,'discarded',0)));raise exception 'FAIL exceeded quantity';exception when check_violation then null;end;
 if (public.stock_variant(o,(select value from cat_ids where key='branch'),(select value from cat_ids where key='blank_variant'))->>'quantity')::integer<>5 then raise exception 'FAIL damaged goods restocked';end if;
 begin perform public.branch_stock_valuation(o,(select value from cat_ids where key='branch'),'',1);raise exception 'FAIL manager valuation access';exception when insufficient_privilege then null;end;
end$$;
reset role;
do $$declare o uuid:=(select value from cat_ids where key='org');begin
 if(select sum(total_cost_paisa) from inventory_private.return_costs where organization_id=o)<>303 or(select sum(restock_cost_paisa) from inventory_private.return_costs where organization_id=o)<>202 or(select sum(writeoff_cost_paisa) from inventory_private.return_costs where organization_id=o)<>101 then raise exception 'FAIL original cost conservation';end if;
 if(select value_paisa from inventory_private.stock_values where organization_id=o and branch_id=(select value from cat_ids where key='branch') and product_id=(select value from cat_ids where key='blank_variant'))<>505 then raise exception 'FAIL original cost restocking';end if;
end$$;
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='cashier'),true);
do $$declare o uuid:=(select value from cat_ids where key='org');s uuid:=(select value from cat_ids where key='credit_sale');begin
 perform public.checkout_receipt(o,s);
 begin perform public.credit_customer_list(o,(select value from cat_ids where key='branch'),'',1);raise exception 'FAIL cashier customer balances';exception when insufficient_privilege then null;end;
 begin perform public.collect_credit_payment(o,s,gen_random_uuid(),1,'cash','','Cashier collection attempt');raise exception 'FAIL cashier collection';exception when insufficient_privilege then null;end;
 begin perform public.quote_sale_return(o,s,jsonb_build_array(jsonb_build_object('saleLineId',(select value from cat_ids where key='line'),'restock',1,'damaged',0,'discarded',0)));raise exception 'FAIL cashier return';exception when insufficient_privilege then null;end;
 begin perform 1 from inventory_private.return_costs;raise exception 'FAIL private return cost leak';exception when insufficient_privilege then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='owner_two'),true);
do $$begin perform public.sale_account((select value from cat_ids where key='org'),(select value from cat_ids where key='credit_sale'));raise exception 'FAIL other tenant account';exception when insufficient_privilege then null;end$$;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='owner'),true);
-- Zero-deposit credit and full paid return; verify customer listing and immutable events.
insert into cat_ids values('unpaid_sale',gen_random_uuid());
select public.finalize_credit_checkout((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),(select value from cat_ids where key='unpaid_sale'),jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='blank_variant'),'quantity',1,'expectedPricePaisa',100,'expectedVersion',1)),0,'',(select value from cat_ids where key='customer'),0,'cash','','Zero deposit fixture credit');
do $$declare o uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch');s uuid:=(select value from cat_ids where key='unpaid_sale');l uuid;r jsonb;begin
 select id into l from public.sale_lines where sale_id=s;
 if exists(select 1 from public.sale_payments where sale_id=s) then raise exception 'FAIL invented zero-deposit payment';end if;
 perform public.post_sale_return(o,s,gen_random_uuid(),jsonb_build_array(jsonb_build_object('saleLineId',l,'restock',0,'damaged',0,'discarded',1)),0,100,'none','','Unpaid goods discarded fixture');
 r:=public.sale_account(o,s);if r->>'netPaisa'<>'0' or r->>'outstandingPaisa'<>'0' then raise exception 'FAIL unpaid full credit cancellation';end if;
 r:=public.credit_customer_detail(o,(select value from cat_ids where key='customer'),1);if r->>'outstandingPaisa'<>'0' or jsonb_array_length(r->'invoices')<>2 then raise exception 'FAIL customer invoice reconciliation %',r;end if;
 r:=public.credit_customer_list(o,b,'BUY-001',1);if(r->>'total')::integer<>1 then raise exception 'FAIL customer search';end if;
 begin update public.credit_payments set amount_paisa=1 where organization_id=o;raise exception 'FAIL editable payment';exception when insufficient_privilege then null;end;
 begin update public.sale_returns set reason='Altered fixture' where organization_id=o;raise exception 'FAIL editable return';exception when insufficient_privilege then null;end;
end$$;
-- A changed return cannot reuse the same request reference.
do $$begin perform public.post_sale_return((select value from cat_ids where key='org'),(select value from cat_ids where key='credit_sale'),(select value from cat_ids where key='return_one'),jsonb_build_array(jsonb_build_object('saleLineId',(select value from cat_ids where key='line'),'restock',1,'damaged',0,'discarded',0)),0,100,'none','','Changed retry reason fixture');raise exception 'FAIL changed return retry';exception when check_violation then null;end$$;
reset role;
update public.subscriptions set expires_at=now()-interval '1 day' where organization_id=(select value from cat_ids where key='org');
set local role authenticated;
do $$begin
 perform public.credit_customer_detail((select value from cat_ids where key='org'),(select value from cat_ids where key='customer'),1);
 begin perform public.collect_credit_payment((select value from cat_ids where key='org'),(select value from cat_ids where key='unpaid_sale'),gen_random_uuid(),1,'cash','','Expired payment fixture');raise exception 'FAIL expired payment';exception when insufficient_privilege then null;end;
end$$;
reset role;
update public.subscriptions set expires_at=now()+interval '1 day' where organization_id=(select value from cat_ids where key='org');
update public.branches set archived_at=now() where id=(select value from cat_ids where key='branch');
set local role authenticated;
do $$begin
 begin perform public.create_credit_customer((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),gen_random_uuid(),'Blocked buyer','BLOCK','Archived branch fixture');raise exception 'FAIL archived customer';exception when insufficient_privilege then null;end;
end$$;
reset role;
update public.branches set archived_at=null where id=(select value from cat_ids where key='branch');
update public.organizations set status='suspended' where id=(select value from cat_ids where key='org');
set local role authenticated;
do $$begin
 begin perform public.collect_credit_payment((select value from cat_ids where key='org'),(select value from cat_ids where key='unpaid_sale'),gen_random_uuid(),1,'cash','','Suspended payment fixture');raise exception 'FAIL suspended payment';exception when insufficient_privilege then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='manager'),true);
do $$begin
 begin perform public.credit_customer_list((select value from cat_ids where key='org'),(select value from cat_ids where key='branch_two'),'',1);raise exception 'FAIL unassigned customer balances';exception when insufficient_privilege then null;end;
end$$;
reset role;set local role anon;
do $$begin perform public.credit_customer_list((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),'',1);raise exception 'FAIL anonymous credit';exception when insufficient_privilege then null;end$$;
reset role;rollback;
select 'PASS linked return ceilings, original-cost conservation, credit payments, reconciliation and cost/role isolation; fixtures rolled back' result;
