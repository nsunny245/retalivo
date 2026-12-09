-- ATT-01 regression. Random synthetic identities; no passwords, real PINs or email.
-- Kiosk bearer credentials below exist only within this rolled-back test transaction.
begin;
create temporary table att_ids(key text primary key,value uuid not null);
create temporary table att_values(key text primary key,value text not null);
grant all on att_ids,att_values to authenticated,anon;
insert into att_ids values('owner',gen_random_uuid()),('other_owner',gen_random_uuid()),('manager',gen_random_uuid()),('cashier',gen_random_uuid());
insert into auth.users(id,email,email_confirmed_at,aud,role) select value,'att-fixture-'||value::text||'@example.invalid',now(),'authenticated','authenticated' from att_ids;
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from att_ids where key='owner'),true);
insert into att_ids values('org',public.bootstrap_organization('Attendance fixture','Counter','Asia/Karachi'));
insert into att_ids select 'branch',id from public.branches where organization_id=(select value from att_ids where key='org');
reset role;
update public.subscriptions set state='active',expires_at=now()+interval '1 day',staff_limit=10,branch_limit=3 where organization_id=(select value from att_ids where key='org');
set local role authenticated;
insert into att_ids values('second_branch',public.add_branch((select value from att_ids where key='org'),'Second counter'));
insert into att_ids values('employee',public.save_employee((select value from att_ids where key='org'),null,null,'EMP-01','Synthetic Attendee','','employee',(select value from att_ids where key='branch'),'2026-12-01','active',null,''));
insert into att_ids values('second_employee',public.save_employee((select value from att_ids where key='org'),null,null,'EMP-02','Other Branch Attendee','','employee',(select value from att_ids where key='second_branch'),'2026-12-01','active',null,''));
select public.set_attendance_pin((select value from att_ids where key='org'),(select value from att_ids where key='employee'),'482619','Synthetic fixture setup');
select public.set_attendance_pin((select value from att_ids where key='org'),(select value from att_ids where key='second_employee'),'482619','Synthetic fixture setup');
insert into att_values select 'token',public.register_attendance_kiosk((select value from att_ids where key='org'),(select value from att_ids where key='branch'),'Fixture tablet')->>'token';
insert into att_values select 'token_two',public.register_attendance_kiosk((select value from att_ids where key='org'),(select value from att_ids where key='second_branch'),'Other fixture tablet')->>'token';
insert into att_values select 'token_retry',public.register_attendance_kiosk((select value from att_ids where key='org'),(select value from att_ids where key='branch'),'Retry fixture tablet')->>'token';
insert into att_values select 'token_limit',public.register_attendance_kiosk((select value from att_ids where key='org'),(select value from att_ids where key='branch'),'Limit fixture tablet')->>'token';
reset role;
do $$begin
 if not exists(select 1 from attendance_private.pins where employee_id=(select value from att_ids where key='employee') and pin_hash<>'482619' and pin_hash like '$2%') then raise exception 'FAIL plaintext or absent PIN';end if;
end$$;
insert into public.memberships(organization_id,user_id,role) values((select value from att_ids where key='org'),(select value from att_ids where key='manager'),'manager'),((select value from att_ids where key='org'),(select value from att_ids where key='cashier'),'cashier');
insert into public.branch_grants(organization_id,user_id,branch_id) values((select value from att_ids where key='org'),(select value from att_ids where key='manager'),(select value from att_ids where key='branch'));
set local role anon;
select set_config('request.jwt.claim.sub','',true);
do $$declare result jsonb; token text:=(select value from att_values where key='token');begin
 if public.attendance_kiosk_context(repeat('0',64)) is not null then raise exception 'FAIL invalid token context';end if;
 if public.attendance_kiosk_context(token) is null then raise exception 'FAIL valid context';end if;
 begin perform * from attendance_private.pins;raise exception 'FAIL anon PIN read';exception when insufficient_privilege then null;end;
 begin perform public.set_attendance_pin((select value from att_ids where key='org'),(select value from att_ids where key='employee'),'999999','Anon attack');raise exception 'FAIL anon PIN change';exception when insufficient_privilege then null;end;
 result:=public.record_kiosk_attendance(token,'EMP-02','482619','check_in',gen_random_uuid());if (result->>'ok')::boolean then raise exception 'FAIL wrong branch PIN';end if;
 result:=public.record_kiosk_attendance(token,'EMP-01','111111','check_in',gen_random_uuid());if (result->>'ok')::boolean then raise exception 'FAIL wrong PIN';end if;
end$$;
insert into att_ids values('request',gen_random_uuid());
do $$declare r jsonb;token text:=(select value from att_values where key='token');req uuid:=(select value from att_ids where key='request');begin
 r:=public.record_kiosk_attendance(token,'EMP-01','482619','check_in',req);if not (r->>'ok')::boolean then raise exception 'FAIL valid checkin: %',r;end if;
 r:=public.record_kiosk_attendance(token,'EMP-01','482619','check_in',req);if not (r->>'replayed')::boolean then raise exception 'FAIL retry';end if;
 r:=public.record_kiosk_attendance(token,'EMP-01','482619','check_in',gen_random_uuid());if (r->>'ok')::boolean then raise exception 'FAIL duplicate checkin';end if;
 r:=public.record_kiosk_attendance(token,'EMP-01','482619','check_out',req);if (r->>'ok')::boolean then raise exception 'FAIL changed retry accepted';end if;
end$$;
reset role;
do $$begin
 if (select count(*) from public.attendance_sessions where organization_id=(select value from att_ids where key='org') and check_out_at is null)<>1 then raise exception 'FAIL one open session';end if;
 if (select count(*) from public.attendance_events where organization_id=(select value from att_ids where key='org'))<>1 then raise exception 'FAIL event duplication';end if;
 begin update public.attendance_events set occurred_at=now()-interval '1 day' where organization_id=(select value from att_ids where key='org');raise exception 'FAIL raw event update';exception when insufficient_privilege then null;end;
 begin update public.branches set archived_at=now() where id=(select value from att_ids where key='branch');raise exception 'FAIL archived open branch';exception when check_violation then null;end;
 begin update public.employees set branch_id=(select value from att_ids where key='second_branch') where id=(select value from att_ids where key='employee');raise exception 'FAIL moved open employee';exception when check_violation then null;end;
end$$;
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from att_ids where key='manager'),true);
do $$declare org uuid:=(select value from att_ids where key='org');branch uuid:=(select value from att_ids where key='branch');emp uuid:=(select value from att_ids where key='employee');r jsonb;begin
 if (select count(*) from public.attendance_events)<>1 then raise exception 'FAIL manager event read';end if;
 begin perform public.record_manual_attendance(org,(select value from att_ids where key='second_branch'),emp,'check_in',gen_random_uuid(),'Foreign branch attack');raise exception 'FAIL manager foreign manual';exception when insufficient_privilege then null;end;
 if exists(select 1 from public.employee_salaries) then raise exception 'FAIL manager salary exposure';end if;
 begin perform * from public.attendance_staff(org,(select value from att_ids where key='second_branch'));raise exception 'FAIL manager foreign branch staff';exception when insufficient_privilege then null;end;
 begin perform public.set_attendance_pin(org,emp,'111111','Manager escalation');raise exception 'FAIL manager PIN reset';exception when insufficient_privilege then null;end;
 r:=public.record_manual_attendance(org,branch,emp,'check_out',gen_random_uuid(),'Fixture supervised checkout');if not (r->>'ok')::boolean then raise exception 'FAIL manager checkout';end if;
 r:=public.record_manual_attendance(org,branch,emp,'check_out',gen_random_uuid(),'Fixture duplicate checkout');if (r->>'ok')::boolean then raise exception 'FAIL checkout without open session';end if;
 begin insert into public.attendance_sessions(organization_id,employee_id,branch_id,check_in_at) values(org,emp,branch,now());raise exception 'FAIL direct session write';exception when insufficient_privilege then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from att_ids where key='cashier'),true);
do $$begin
 if exists(select 1 from public.attendance_events) then raise exception 'FAIL cashier events';end if;
 begin perform public.register_attendance_kiosk((select value from att_ids where key='org'),(select value from att_ids where key='branch'),'Cashier attack');raise exception 'FAIL cashier kiosk';exception when insufficient_privilege then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from att_ids where key='other_owner'),true);
insert into att_ids values('other_org',public.bootstrap_organization('Unrelated tenant','Other shop','UTC'));
do $$begin
 if exists(select 1 from public.attendance_events) or exists(select 1 from public.attendance_sessions) then raise exception 'FAIL cross tenant attendance';end if;
 begin perform * from public.attendance_staff((select value from att_ids where key='org'),(select value from att_ids where key='branch'));raise exception 'FAIL cross tenant staff';exception when insufficient_privilege then null;end;
end$$;
-- Managers can close a retained session after deactivation, but cannot start an inactive employee.
select set_config('request.jwt.claim.sub',(select value::text from att_ids where key='manager'),true);
select public.record_manual_attendance((select value from att_ids where key='org'),(select value from att_ids where key='branch'),(select value from att_ids where key='employee'),'check_in',gen_random_uuid(),'Fixture before deactivation');
reset role;
update public.employees set status='inactive' where id=(select value from att_ids where key='employee');
set local role anon;
select set_config('request.jwt.claim.sub','',true);
do $$declare r jsonb;begin
 r:=public.record_kiosk_attendance((select value from att_values where key='token'),'EMP-01','482619','check_in',gen_random_uuid());if (r->>'ok')::boolean then raise exception 'FAIL inactive checkin';end if;
end$$;
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from att_ids where key='manager'),true);
do $$declare r jsonb;begin
 r:=public.record_manual_attendance((select value from att_ids where key='org'),(select value from att_ids where key='branch'),(select value from att_ids where key='employee'),'check_out',gen_random_uuid(),'Close retained inactive session');if not (r->>'ok')::boolean then raise exception 'FAIL inactive cleanup checkout';end if;
 r:=public.record_manual_attendance((select value from att_ids where key='org'),(select value from att_ids where key='branch'),(select value from att_ids where key='employee'),'check_in',gen_random_uuid(),'Inactive manual attempt');if (r->>'ok')::boolean then raise exception 'FAIL inactive manual checkin';end if;
end$$;
reset role;
update public.employees set status='active' where id=(select value from att_ids where key='employee');
select set_config('request.jwt.claim.sub','',true);
-- Check lockout survives individual successful RPC transactions by inspecting persisted counters.
set local role anon;
do $$declare r jsonb;begin
 for i in 1..5 loop r:=public.record_kiosk_attendance((select value from att_values where key='token'),'EMP-01','000000','check_in',gen_random_uuid());end loop;
 r:=public.record_kiosk_attendance((select value from att_values where key='token_retry'),'EMP-01','482619','check_in',gen_random_uuid());if not coalesce((r->>'limited')::boolean,false) then raise exception 'FAIL global employee lockout';end if;
end$$;
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from att_ids where key='owner'),true);
select public.set_attendance_pin((select value from att_ids where key='org'),(select value from att_ids where key='employee'),'482619','Fixture lockout reset');
set local role anon;
select set_config('request.jwt.claim.sub','',true);
do $$declare r jsonb;begin
 r:=public.record_kiosk_attendance((select value from att_values where key='token'),'EMP-01','482619','check_in',gen_random_uuid());if not (r->>'ok')::boolean then raise exception 'FAIL reset PIN attendance';end if;
end$$;
reset role;
update public.subscriptions set state='expired' where organization_id=(select value from att_ids where key='org');
set local role anon;
do $$begin if public.attendance_kiosk_context((select value from att_values where key='token')) is not null then raise exception 'FAIL expired subscription';end if;end$$;
reset role;
update public.subscriptions set state='active' where organization_id=(select value from att_ids where key='org');
update public.organizations set status='suspended' where id=(select value from att_ids where key='org');
set local role anon;
do $$declare r jsonb;begin
 if public.attendance_kiosk_context((select value from att_values where key='token')) is not null then raise exception 'FAIL suspended context';end if;
 r:=public.record_kiosk_attendance((select value from att_values where key='token'),'EMP-01','482619','check_out',gen_random_uuid());if (r->>'ok')::boolean then raise exception 'FAIL suspended attendance';end if;
end$$;
reset role;
update public.organizations set status='active' where id=(select value from att_ids where key='org');
update attendance_private.kiosks set expires_at=now()-interval '1 second' where token_hash=encode(sha256(convert_to((select value from att_values where key='token_two'),'UTF8')),'hex');
set local role anon;
do $$begin if public.attendance_kiosk_context((select value from att_values where key='token_two')) is not null then raise exception 'FAIL expired kiosk';end if;end$$;
select public.end_attendance_kiosk((select value from att_values where key='token'));
do $$begin if public.attendance_kiosk_context((select value from att_values where key='token')) is not null then raise exception 'FAIL ended kiosk';end if;end$$;
-- Per-device limits include unknown employee IDs and commit as ordinary JSON failures.
set local role anon;
do $$declare r jsonb;begin
 for i in 1..30 loop r:=public.record_kiosk_attendance((select value from att_values where key='token_limit'),'UNKNOWN','000000','check_in',gen_random_uuid());end loop;
 r:=public.record_kiosk_attendance((select value from att_values where key='token_limit'),'UNKNOWN','000000','check_in',gen_random_uuid());if not coalesce((r->>'limited')::boolean,false) then raise exception 'FAIL device rate limit';end if;
end$$;
reset role;
do $$begin
 if exists(select 1 from public.attendance_events e join public.attendance_sessions s on s.id=e.session_id where e.organization_id=(select value from att_ids where key='org') and (e.occurred_at<now() or e.occurred_at>clock_timestamp() or (e.kind='check_in' and e.occurred_at<>s.check_in_at) or (e.kind='check_out' and e.occurred_at<>s.check_out_at))) then raise exception 'FAIL server timestamps';end if;
end$$;
-- Creator permission revocation immediately disables already-issued bearer credentials.
delete from public.branch_grants where user_id=(select value from att_ids where key='manager');
update public.memberships set role='employee' where user_id=(select value from att_ids where key='owner') and organization_id=(select value from att_ids where key='org');
set local role anon;
do $$begin if public.attendance_kiosk_context((select value from att_values where key='token_retry')) is not null then raise exception 'FAIL creator role revocation';end if;end$$;
reset role;
rollback;
select 'PASS: ATT-01 PIN hashing, scoped kiosk, retries, session integrity, roles, raw history, lockout, inactive/suspended/revoked/expired denial; fixtures rolled back' as result;
