-- Run after migration 0003. Transaction-only fixtures: no passwords or outbound email.
begin;
create temporary table invite_test_ids(key text primary key,value uuid not null);
insert into invite_test_ids values('owner',gen_random_uuid()),('staff',gen_random_uuid()),('other',gen_random_uuid()),('unverified',gen_random_uuid());
grant all on invite_test_ids to authenticated;
insert into auth.users(id,email,email_confirmed_at,aud,role)
select value,'invitation-test-'||value::text||'@example.invalid',case when key='unverified' then null else now() end,'authenticated','authenticated' from invite_test_ids;
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from invite_test_ids where key='owner'),true);
insert into invite_test_ids values('org',public.bootstrap_organization('Invitation fixture','Main','UTC'));
insert into invite_test_ids select 'branch',id from public.branches where organization_id=(select value from invite_test_ids where key='org');
do $$begin
 begin perform public.invite_staff((select value from invite_test_ids where key='org'),'test@example.invalid','employee',(select value from invite_test_ids where key='branch'));raise exception 'FAIL expired subscription';exception when insufficient_privilege then null;end;
end$$;
reset role;
update public.subscriptions set state='active',expires_at=now()+interval '1 day',staff_limit=1 where organization_id=(select value from invite_test_ids where key='org');
set local role authenticated;
insert into invite_test_ids values('invitation',public.invite_staff((select value from invite_test_ids where key='org'),'invitation-test-'||(select value from invite_test_ids where key='staff')::text||'@example.invalid','manager',(select value from invite_test_ids where key='branch')));
do $$begin
 begin perform public.invite_staff((select value from invite_test_ids where key='org'),'new@example.invalid','employee',(select value from invite_test_ids where key='branch'));raise exception 'FAIL reserved staff limit';exception when check_violation then null;end;
 begin perform public.invite_staff((select value from invite_test_ids where key='org'),'new@example.invalid','owner',(select value from invite_test_ids where key='branch'));raise exception 'FAIL owner escalation';exception when invalid_parameter_value then null;end;
 begin perform public.invite_staff((select value from invite_test_ids where key='org'),'invitation-test-'||(select value from invite_test_ids where key='staff')::text||'@example.invalid','employee',(select value from invite_test_ids where key='branch'));raise exception 'FAIL duplicate invitation';exception when unique_violation then null;end;
 begin insert into public.staff_invitations(organization_id,email,role,branch_id,created_by) values((select value from invite_test_ids where key='org'),'direct@example.invalid','employee',(select value from invite_test_ids where key='branch'),auth.uid());raise exception 'FAIL direct insert';exception when insufficient_privilege then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from invite_test_ids where key='other'),true);
do $$begin
 if exists(select 1 from public.pending_staff_invitations()) or exists(select 1 from public.staff_invitations) then raise exception 'FAIL invitation email leak';end if;
 begin perform public.accept_staff_invitation((select value from invite_test_ids where key='invitation'));raise exception 'FAIL wrong email accepted';exception when insufficient_privilege then null;end;
 begin perform public.revoke_staff_invitation((select value from invite_test_ids where key='invitation'));raise exception 'FAIL foreign revoke';exception when insufficient_privilege then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from invite_test_ids where key='staff'),true);
do $$declare org uuid:=(select value from invite_test_ids where key='org');inv uuid:=(select value from invite_test_ids where key='invitation');begin
 if (select count(*) from public.pending_staff_invitations())<>1 then raise exception 'FAIL own invitation missing';end if;
 if public.accept_staff_invitation(inv)<>org or public.accept_staff_invitation(inv)<>org then raise exception 'FAIL acceptance or retry';end if;
 if not exists(select 1 from public.memberships where organization_id=org and user_id=auth.uid() and role='manager') then raise exception 'FAIL role';end if;
 if (select count(*) from public.branches where organization_id=org)<>1 then raise exception 'FAIL branch grant';end if;
 if exists(select 1 from public.subscriptions) then raise exception 'FAIL staff billing access';end if;
 begin perform public.invite_staff(org,'attack@example.invalid','employee',(select value from invite_test_ids where key='branch'));raise exception 'FAIL manager invite';exception when insufficient_privilege then null;end;
end$$;
reset role;
update public.subscriptions set staff_limit=4 where organization_id=(select value from invite_test_ids where key='org');
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from invite_test_ids where key='owner'),true);
insert into invite_test_ids values('revoked',public.invite_staff((select value from invite_test_ids where key='org'),'invitation-test-'||(select value from invite_test_ids where key='other')::text||'@example.invalid','cashier',(select value from invite_test_ids where key='branch')));
select public.revoke_staff_invitation((select value from invite_test_ids where key='revoked'));
insert into invite_test_ids values('expired',public.invite_staff((select value from invite_test_ids where key='org'),'invitation-test-'||(select value from invite_test_ids where key='other')::text||'@example.invalid','employee',(select value from invite_test_ids where key='branch')));
insert into invite_test_ids values('unverified_invite',public.invite_staff((select value from invite_test_ids where key='org'),'invitation-test-'||(select value from invite_test_ids where key='unverified')::text||'@example.invalid','employee',(select value from invite_test_ids where key='branch')));
reset role;
update public.staff_invitations set expires_at=now()-interval '1 second' where id=(select value from invite_test_ids where key='expired');
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from invite_test_ids where key='other'),true);
do $$begin
 begin perform public.accept_staff_invitation((select value from invite_test_ids where key='revoked'));raise exception 'FAIL revoked accepted';exception when insufficient_privilege then null;end;
 begin perform public.accept_staff_invitation((select value from invite_test_ids where key='expired'));raise exception 'FAIL expired accepted';exception when insufficient_privilege then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from invite_test_ids where key='unverified'),true);
do $$begin
 if exists(select 1 from public.pending_staff_invitations()) then raise exception 'FAIL unverified discovery';end if;
 begin perform public.accept_staff_invitation((select value from invite_test_ids where key='unverified_invite'));raise exception 'FAIL unverified accepted';exception when insufficient_privilege then null;end;
end$$;
reset role;
rollback;
select 'PASS: invitation identity, role, RLS, entitlement, limits, retries, expiry and revocation; fixtures rolled back' as result;
