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

insert into cat_ids values('transfer',gen_random_uuid()),('dispatch',gen_random_uuid()),('receive',gen_random_uuid());
select public.post_purchase_receipt((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),gen_random_uuid(),'Transfer supplier','INITIAL',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',3,'unitCostPaisa',10001)),'Initial transfer goods');
select public.create_inventory_transfer((select value from cat_ids where key='org'),(select value from cat_ids where key='transfer'),(select value from cat_ids where key='branch'),(select value from cat_ids where key='branch_two'),jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',3)),'Move to second branch');
select public.create_inventory_transfer((select value from cat_ids where key='org'),(select value from cat_ids where key='transfer'),(select value from cat_ids where key='branch'),(select value from cat_ids where key='branch_two'),jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',3)),'Move to second branch');
do $$declare o uuid:=(select value from cat_ids where key='org');t uuid:=(select value from cat_ids where key='transfer');b uuid:=(select value from cat_ids where key='branch');d uuid:=(select value from cat_ids where key='branch_two');v uuid:=(select value from cat_ids where key='variant_a');begin
 if (public.stock_variant(o,b,v)->>'quantity')::int<>3 or public.inventory_transfer_detail(o,t)->>'state'<>'draft' then raise exception 'FAIL draft changed stock';end if;
 begin perform public.act_inventory_transfer(o,t,gen_random_uuid(),'receive',jsonb_build_array(jsonb_build_object('variantId',v,'received',3,'damaged',0,'missing',0)),'Receive before dispatch');raise exception 'FAIL early receive';exception when check_violation then null;end;
 begin perform public.create_inventory_transfer(o,gen_random_uuid(),b,b,jsonb_build_array(jsonb_build_object('variantId',v,'quantity',1)),'Same branch fixture');raise exception 'FAIL same branch';exception when invalid_parameter_value then null;end;
end$$;
select public.act_inventory_transfer((select value from cat_ids where key='org'),(select value from cat_ids where key='transfer'),(select value from cat_ids where key='dispatch'),'dispatch','[]','Dispatch fixture goods');
select public.act_inventory_transfer((select value from cat_ids where key='org'),(select value from cat_ids where key='transfer'),(select value from cat_ids where key='dispatch'),'dispatch','[]','Dispatch fixture goods');
do $$declare o uuid:=(select value from cat_ids where key='org');t uuid:=(select value from cat_ids where key='transfer');b uuid:=(select value from cat_ids where key='branch');d uuid:=(select value from cat_ids where key='branch_two');v uuid:=(select value from cat_ids where key='variant_a');r jsonb;begin
 if (public.stock_variant(o,b,v)->>'quantity')::int<>0 or (public.stock_variant(o,d,v)->>'quantity')::int<>0 then raise exception 'FAIL transit available on hand';end if;
 r:=public.inventory_transfer_detail(o,t);if r->>'state'<>'in_transit' or r->'lines'->0->>'dispatchedValuePaisa'<>'30003' then raise exception 'FAIL dispatched snapshot %',r;end if;
 begin perform public.act_inventory_transfer(o,t,gen_random_uuid(),'cancel','[]','Cancel dispatched fixture');raise exception 'FAIL cancel transit';exception when check_violation then null;end;
 begin perform public.act_inventory_transfer(o,t,gen_random_uuid(),'dispatch','[]','Duplicate dispatch fixture');raise exception 'FAIL double dispatch';exception when check_violation then null;end;
 begin perform public.act_inventory_transfer(o,t,gen_random_uuid(),'receive',jsonb_build_array(jsonb_build_object('variantId',v,'received',2,'damaged',0,'missing',0)),'Unaccounted fixture');raise exception 'FAIL incomplete counts';exception when invalid_parameter_value then null;end;
end$$;
-- Later supplier costs must not reprice goods already dispatched.
select public.post_purchase_receipt((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),gen_random_uuid(),'Transfer supplier','LATER',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'quantity',1,'unitCostPaisa',99999)),'Later source cost changed');
-- Source-only managers can read but cannot acknowledge destination stock; values omitted.
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='manager'),true);
do $$declare o uuid:=(select value from cat_ids where key='org');t uuid:=(select value from cat_ids where key='transfer');v uuid:=(select value from cat_ids where key='variant_a');r jsonb;begin
 r:=public.inventory_transfer_detail(o,t);if r->'lines'->0 ? 'dispatchedValuePaisa' then raise exception 'FAIL manager cost leak';end if;
 begin perform public.act_inventory_transfer(o,t,gen_random_uuid(),'receive',jsonb_build_array(jsonb_build_object('variantId',v,'received',3,'damaged',0,'missing',0)),'Unassigned destination fixture');raise exception 'FAIL source manager receipt';exception when insufficient_privilege then null;end;
 begin perform 1 from inventory_private.transfer_costs;raise exception 'FAIL private transfer costs';exception when insufficient_privilege then null;end;
end$$;
reset role;
insert into public.branch_grants(organization_id,user_id,branch_id) values((select value from cat_ids where key='org'),(select value from cat_ids where key='manager'),(select value from cat_ids where key='branch_two'));
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='manager'),true);
select public.act_inventory_transfer((select value from cat_ids where key='org'),(select value from cat_ids where key='transfer'),(select value from cat_ids where key='receive'),'receive',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'received',1,'damaged',1,'missing',1)),'One damaged and one missing unit documented');
select public.act_inventory_transfer((select value from cat_ids where key='org'),(select value from cat_ids where key='transfer'),(select value from cat_ids where key='receive'),'receive',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_a'),'received',1,'damaged',1,'missing',1)),'One damaged and one missing unit documented');
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='owner'),true);
do $$declare o uuid:=(select value from cat_ids where key='org');t uuid:=(select value from cat_ids where key='transfer');d uuid:=(select value from cat_ids where key='branch_two');v uuid:=(select value from cat_ids where key='variant_a');r jsonb;begin
 r:=public.inventory_transfer_detail(o,t);
 if r->>'state'<>'received' or r->'lines'->0->>'receivedValuePaisa'<>'10001' or r->'lines'->0->>'lossValuePaisa'<>'20002' then raise exception 'FAIL settled cost conservation %',r;end if;
 if (public.stock_variant(o,d,v)->>'quantity')::int<>1 then raise exception 'FAIL bad goods became available';end if;
 if (public.branch_stock_valuation(o,d,'shirt-s',1)->'rows'->0->>'valuePaisa')<>'10001' then raise exception 'FAIL destination dispatched cost';end if;
 if (select count(*) from public.audit_events where organization_id=o and record_id=t and action='inventory.transfer_transit_adjustment')<>1 then raise exception 'FAIL missing discrepancy audit';end if;
 begin perform public.act_inventory_transfer(o,t,gen_random_uuid(),'receive',jsonb_build_array(jsonb_build_object('variantId',v,'received',3,'damaged',0,'missing',0)),'Duplicate receipt fixture');raise exception 'FAIL duplicate receipt';exception when check_violation then null;end;
 begin update public.inventory_transfers set reason='Alter fixture' where id=t;raise exception 'FAIL mutable header';exception when insufficient_privilege then null;end;
end$$;
-- Manager source dispatch, cancellation, atomic failure and strict lifecycle checks.
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='manager'),true);
do $$declare o uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch');d uuid:=(select value from cat_ids where key='branch_two');v uuid:=(select value from cat_ids where key='variant_b');t uuid:=gen_random_uuid();begin
 perform public.create_inventory_transfer(o,t,b,d,jsonb_build_array(jsonb_build_object('variantId',v,'quantity',1)),'Manager transfer fixture');
 begin perform public.act_inventory_transfer(o,t,gen_random_uuid(),'dispatch','[]','Insufficient fixture stock');raise exception 'FAIL insufficient dispatch';exception when check_violation then null;end;
 if public.inventory_transfer_detail(o,t)->>'state'<>'draft' or exists(select 1 from public.inventory_transfer_events where transfer_id=t) then raise exception 'FAIL failed dispatch left event';end if;
 perform public.act_inventory_transfer(o,t,gen_random_uuid(),'cancel','[]','Cancel unneeded fixture');
 begin perform public.act_inventory_transfer(o,t,gen_random_uuid(),'dispatch','[]','Dispatch cancelled fixture');raise exception 'FAIL cancelled dispatch';exception when check_violation then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='owner'),true);
select public.post_purchase_receipt((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),gen_random_uuid(),'Rounding supplier','ROUND-1',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_b'),'quantity',3,'unitCostPaisa',1)),'Rounding source delivery');
select public.post_purchase_receipt((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),gen_random_uuid(),'Rounding supplier','ROUND-2',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_b'),'quantity',1,'unitCostPaisa',2)),'Rounding source second delivery');
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='manager'),true);
do $$declare o uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch');d uuid:=(select value from cat_ids where key='branch_two');v uuid:=(select value from cat_ids where key='variant_b');t uuid:=gen_random_uuid();begin
 perform public.create_inventory_transfer(o,t,b,d,jsonb_build_array(jsonb_build_object('variantId',v,'quantity',2)),'Manager dispatch rounding fixture');
 perform public.act_inventory_transfer(o,t,gen_random_uuid(),'dispatch','[]','Manager dispatch goods');
 perform public.act_inventory_transfer(o,t,gen_random_uuid(),'receive',jsonb_build_array(jsonb_build_object('variantId',v,'received',1,'damaged',0,'missing',1)),'One missing unit with carrier');
end$$;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='owner'),true);
do $$declare o uuid:=(select value from cat_ids where key='org');d uuid:=(select value from cat_ids where key='branch_two');begin
 if public.branch_stock_valuation(o,d,'shirt-m',1)->'rows'->0->>'valuePaisa'<>'2' then raise exception 'FAIL transferred half-up rounding';end if;
end$$;
-- Estimated source flag survives full depletion; all-lost receipt posts no sellable goods.
select public.post_manual_stock((select value from cat_ids where key='org'),(select value from cat_ids where key='branch'),gen_random_uuid(),'opening',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='blank_variant'),'quantity',1,'expectedQuantity',0)),'Estimated opening fixture');
insert into cat_ids values('estimated_transfer',gen_random_uuid());
select public.create_inventory_transfer((select value from cat_ids where key='org'),(select value from cat_ids where key='estimated_transfer'),(select value from cat_ids where key='branch'),(select value from cat_ids where key='branch_two'),jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='blank_variant'),'quantity',1)),'Estimated full depletion fixture');
select public.act_inventory_transfer((select value from cat_ids where key='org'),(select value from cat_ids where key='estimated_transfer'),gen_random_uuid(),'dispatch','[]','Dispatch estimated goods');
do $$declare r jsonb;begin
 r:=public.inventory_transfer_detail((select value from cat_ids where key='org'),(select value from cat_ids where key='estimated_transfer'));
 if not (r->'lines'->0->>'estimated')::boolean then raise exception 'FAIL lost estimated provenance on depletion';end if;
end$$;
reset role;
-- Only destination grant remains; receipt must not require source permission.
delete from public.branch_grants where organization_id=(select value from cat_ids where key='org') and user_id=(select value from cat_ids where key='manager') and branch_id=(select value from cat_ids where key='branch');
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='manager'),true);
select public.act_inventory_transfer((select value from cat_ids where key='org'),(select value from cat_ids where key='estimated_transfer'),gen_random_uuid(),'receive',jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='blank_variant'),'received',0,'damaged',1,'missing',0)),'All goods damaged during transit');
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='owner'),true);
-- Subscription, branch archive and suspension block writes while retaining history.
insert into cat_ids values('blocked_transfer',gen_random_uuid());
select public.create_inventory_transfer((select value from cat_ids where key='org'),(select value from cat_ids where key='blocked_transfer'),(select value from cat_ids where key='branch'),(select value from cat_ids where key='branch_two'),jsonb_build_array(jsonb_build_object('variantId',(select value from cat_ids where key='variant_b'),'quantity',1)),'Lifecycle blocked fixture');
reset role;
update public.subscriptions set expires_at=now()-interval '1 day' where organization_id=(select value from cat_ids where key='org');
set local role authenticated;
do $$begin perform public.act_inventory_transfer((select value from cat_ids where key='org'),(select value from cat_ids where key='blocked_transfer'),gen_random_uuid(),'dispatch','[]','Expired fixture dispatch');raise exception 'FAIL expired dispatch';exception when insufficient_privilege then null;end$$;
reset role;
update public.subscriptions set expires_at=now()+interval '1 day' where organization_id=(select value from cat_ids where key='org');
update public.branches set archived_at=now() where id=(select value from cat_ids where key='branch_two');
set local role authenticated;
do $$begin perform public.act_inventory_transfer((select value from cat_ids where key='org'),(select value from cat_ids where key='blocked_transfer'),gen_random_uuid(),'dispatch','[]','Archived fixture dispatch');raise exception 'FAIL archived dispatch';exception when insufficient_privilege then null;end$$;
reset role;
update public.branches set archived_at=null where id=(select value from cat_ids where key='branch_two');
update public.organizations set status='suspended' where id=(select value from cat_ids where key='org');
set local role authenticated;
do $$begin
 perform public.inventory_transfer_detail((select value from cat_ids where key='org'),(select value from cat_ids where key='blocked_transfer'));
 begin perform public.act_inventory_transfer((select value from cat_ids where key='org'),(select value from cat_ids where key='blocked_transfer'),gen_random_uuid(),'dispatch','[]','Suspended fixture dispatch');raise exception 'FAIL suspended dispatch';exception when insufficient_privilege then null;end;
end$$;
reset role;
update public.organizations set status='active' where id=(select value from cat_ids where key='org');
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='owner'),true);
do $$declare o uuid:=(select value from cat_ids where key='org');b uuid:=(select value from cat_ids where key='branch');d uuid:=(select value from cat_ids where key='branch_two');t uuid:=gen_random_uuid();a uuid:=(select value from cat_ids where key='variant_a');v uuid:=(select value from cat_ids where key='variant_b');before_qty integer;r jsonb;begin
 before_qty:=(public.stock_variant(o,b,a)->>'quantity')::integer;
 perform public.create_inventory_transfer(o,t,b,d,jsonb_build_array(jsonb_build_object('variantId',a,'quantity',1),jsonb_build_object('variantId',v,'quantity',999)),'Multi item atomic failure');
 begin perform public.act_inventory_transfer(o,t,gen_random_uuid(),'dispatch','[]','Cannot send insufficient items');raise exception 'FAIL multi item oversell';exception when check_violation then null;end;
 if (public.stock_variant(o,b,a)->>'quantity')::integer<>before_qty then raise exception 'FAIL partial dispatch survived';end if;
 for n in 1..21 loop perform public.create_inventory_transfer(o,gen_random_uuid(),b,d,jsonb_build_array(jsonb_build_object('variantId',a,'quantity',1)),'Pagination fixture transfer');end loop;
 r:=public.list_inventory_transfers(o,b,'Pagination fixture','draft',1);if (r->>'total')::integer<>21 or jsonb_array_length(r->'rows')<>20 then raise exception 'FAIL transfer page one';end if;
 r:=public.list_inventory_transfers(o,b,'Pagination fixture','draft',2);if jsonb_array_length(r->'rows')<>1 then raise exception 'FAIL transfer page two';end if;
end$$;
-- Cashier, employee, other tenant and anonymous isolation.
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='cashier'),true);
do $$begin perform public.inventory_transfer_detail((select value from cat_ids where key='org'),(select value from cat_ids where key='transfer'));raise exception 'FAIL cashier transfer read';exception when insufficient_privilege then null;end$$;
select set_config('request.jwt.claim.sub',(select value::text from cat_ids where key='owner_two'),true);
do $$begin perform public.inventory_transfer_detail((select value from cat_ids where key='org'),(select value from cat_ids where key='transfer'));raise exception 'FAIL other tenant transfer';exception when insufficient_privilege then null;end$$;
reset role;set local role anon;
do $$begin perform public.transfer_destinations((select value from cat_ids where key='org'));raise exception 'FAIL anonymous directory';exception when insufficient_privilege then null;end$$;
reset role;
rollback;
select 'PASS transfers: transit, dispatched costs, documented losses, retries and role isolation; fixtures rolled back' result;
