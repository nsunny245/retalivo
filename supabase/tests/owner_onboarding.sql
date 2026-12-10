-- Regression checks for Gate B. Run as postgres in a development database.
-- All fixtures and writes are rolled back. No passwords, sessions or real email are created.
begin;
create temporary table test_ids(key text primary key,value uuid not null);
insert into test_ids values('owner_a',gen_random_uuid()),('owner_b',gen_random_uuid()),('manager',gen_random_uuid()),('unverified',gen_random_uuid());
grant select,insert,update on test_ids to authenticated;
insert into auth.users(id,email,email_confirmed_at,aud,role)
select value,'retalivo-test-'||value::text||'@example.invalid',case when key='unverified' then null else now() end,'authenticated','authenticated' from test_ids;
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from test_ids where key='unverified'),true);
do $$begin
  begin perform public.bootstrap_organization('Unverified shop','Main','Asia/Karachi');raise exception 'FAIL: unverified user provisioned';
  exception when insufficient_privilege then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from test_ids where key='owner_a'),true);
insert into test_ids values('org_a',public.bootstrap_organization('Test A','A Main','Asia/Karachi'));
do $$declare org uuid;begin
  select value into org from test_ids where key='org_a';
  if public.bootstrap_organization('Retry A','Other branch','UTC')<>org then raise exception 'FAIL: bootstrap retry duplicated organization';end if;
  if (select count(*) from public.branches where organization_id=org)<>1 then raise exception 'FAIL: bootstrap branch count';end if;
  begin perform public.add_branch(org,'Denied while inactive');raise exception 'FAIL: expired subscription allowed write';
  exception when insufficient_privilege then null;end;
  begin insert into public.branches(organization_id,name) values(org,'Direct insert');raise exception 'FAIL: direct insert allowed';
  exception when insufficient_privilege then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from test_ids where key='owner_b'),true);
insert into test_ids values('org_b',public.bootstrap_organization('Test B','B Main','Asia/Karachi'));
do $$declare target uuid;begin
  select value into target from test_ids where key='org_a';
  if exists(select 1 from public.organizations where id=target) then raise exception 'FAIL: foreign organization visible';end if;
  if exists(select 1 from public.branches where organization_id=target) then raise exception 'FAIL: foreign branches visible';end if;
  if exists(select 1 from public.memberships where organization_id=target) then raise exception 'FAIL: foreign memberships visible';end if;
  begin perform public.add_branch(target,'Tenant attack');raise exception 'FAIL: foreign RPC allowed';
  exception when insufficient_privilege then null;end;
end$$;
reset role;
update public.subscriptions set state='active',expires_at=now()+interval '1 day',branch_limit=1 where organization_id=(select value from test_ids where key='org_a');
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from test_ids where key='owner_a'),true);
do $$begin
  begin perform public.add_branch((select value from test_ids where key='org_a'),'Limit test');raise exception 'FAIL: branch limit bypassed';
  exception when check_violation then null;end;
end$$;
reset role;
update public.subscriptions set branch_limit=2 where organization_id=(select value from test_ids where key='org_a');
set local role authenticated;
insert into test_ids values('second_branch',public.add_branch((select value from test_ids where key='org_a'),'A Second'));
do $$begin
  if not exists(select 1 from public.audit_events where record_id=(select value from test_ids where key='second_branch') and action='branch.created') then raise exception 'FAIL: missing audit';end if;
end$$;
reset role;
insert into public.memberships(organization_id,user_id,role) values((select value from test_ids where key='org_a'),(select value from test_ids where key='manager'),'manager');
insert into public.branch_grants(organization_id,user_id,branch_id) values((select value from test_ids where key='org_a'),(select value from test_ids where key='manager'),(select value from test_ids where key='second_branch'));
insert into test_ids values('protected_style',gen_random_uuid()),('protected_product',gen_random_uuid());
insert into public.product_styles(id,organization_id,name) values((select value from test_ids where key='protected_style'),(select value from test_ids where key='org_a'),'Protected cost');
insert into public.products(id,organization_id,style_id,name,sku,price_paisa) values((select value from test_ids where key='protected_product'),(select value from test_ids where key='org_a'),(select value from test_ids where key='protected_style'),'Protected cost','PRIVATE-TEST',10000);
insert into public.product_costs(organization_id,product_id,cost_paisa) values((select value from test_ids where key='org_a'),(select value from test_ids where key='protected_product'),5000);
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from test_ids where key='manager'),true);
do $$begin
  if (select count(*) from public.branches where organization_id=(select value from test_ids where key='org_a'))<>1 then raise exception 'FAIL: manager branch scope';end if;
  if exists(select 1 from public.product_costs where organization_id=(select value from test_ids where key='org_a')) then raise exception 'FAIL: manager saw protected costs';end if;
  if exists(select 1 from public.subscriptions where organization_id=(select value from test_ids where key='org_a')) then raise exception 'FAIL: manager saw billing';end if;
  begin perform public.archive_branch((select value from test_ids where key='org_a'),(select value from test_ids where key='second_branch'),'Manager attack');raise exception 'FAIL: manager archived branch';
  exception when insufficient_privilege then null;end;
end$$;
reset role;
update public.organizations set status='suspended' where id=(select value from test_ids where key='org_a');
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from test_ids where key='owner_a'),true);
do $$begin
  if not exists(select 1 from public.organizations where id=(select value from test_ids where key='org_a')) then raise exception 'FAIL: suspended owner lost retained access';end if;
  begin perform public.archive_branch((select value from test_ids where key='org_a'),(select value from test_ids where key='second_branch'),'Suspended write');raise exception 'FAIL: suspension bypassed';
  exception when insufficient_privilege then null;end;
end$$;
reset role;
update public.organizations set status='active' where id=(select value from test_ids where key='org_a');
set local role authenticated;
select public.archive_branch((select value from test_ids where key='org_a'),(select value from test_ids where key='second_branch'),'Regression test archive');
do $$declare target uuid;begin
  if not exists(select 1 from public.branches where id=(select value from test_ids where key='second_branch') and archived_at is not null) then raise exception 'FAIL: archive deleted history';end if;
  select id into target from public.branches where organization_id=(select value from test_ids where key='org_a') and archived_at is null;
  begin perform public.archive_branch((select value from test_ids where key='org_a'),target,'Last branch test');raise exception 'FAIL: last branch archived';
  exception when check_violation then null;end;
end$$;
reset role;
delete from public.branch_grants where user_id=(select value from test_ids where key='manager');
delete from public.memberships where user_id=(select value from test_ids where key='manager');
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from test_ids where key='manager'),true);
do $$begin
  if exists(select 1 from public.organizations where id=(select value from test_ids where key='org_a')) then raise exception 'FAIL: revoked member retained access';end if;
  if exists(select 1 from public.branches where organization_id=(select value from test_ids where key='org_a')) then raise exception 'FAIL: revoked branch access';end if;
end$$;
reset role;
rollback;
select 'PASS: verification, idempotency, isolation, permissions, subscription limits, suspension, archive and revocation; fixtures rolled back' as result;
