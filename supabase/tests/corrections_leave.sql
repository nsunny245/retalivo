-- ATT-03 rollback-only fixtures: no passwords, real staff or outbound messages.
begin;
create temporary table rq_ids(key text primary key,value uuid not null);
create temporary table rq_days(key text primary key,value date not null);
grant all on rq_ids,rq_days to authenticated,anon;
insert into rq_ids values('owner',gen_random_uuid()),('manager',gen_random_uuid()),('reviewer',gen_random_uuid()),('worker',gen_random_uuid()),('worker_two',gen_random_uuid()),('outsider',gen_random_uuid());
insert into rq_days values('today',(clock_timestamp() at time zone 'Asia/Karachi')::date),('day',(clock_timestamp() at time zone 'Asia/Karachi')::date-3);
insert into auth.users(id,email,email_confirmed_at,aud,role) select value,'request-fixture-'||value::text||'@example.invalid',now(),'authenticated','authenticated' from rq_ids;
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='owner'),true);
insert into rq_ids values('org',public.bootstrap_organization('Request fixture','Counter','Asia/Karachi'));
insert into rq_ids select 'branch',id from public.branches where organization_id=(select value from rq_ids where key='org');
reset role;
update public.subscriptions set state='active',expires_at=now()+interval '1 day',staff_limit=10 where organization_id=(select value from rq_ids where key='org');
insert into public.memberships(organization_id,user_id,role) select (select value from rq_ids where key='org'),value,case when key in ('manager','reviewer') then 'manager' else 'employee' end from rq_ids where key in ('manager','reviewer','worker','worker_two');
insert into public.branch_grants(organization_id,user_id,branch_id) select (select value from rq_ids where key='org'),value,(select value from rq_ids where key='branch') from rq_ids where key in ('manager','reviewer','worker','worker_two');
insert into rq_ids values('emp',gen_random_uuid()),('emp_two',gen_random_uuid()),('emp_manager',gen_random_uuid()),('raw',gen_random_uuid()),('open',gen_random_uuid());
insert into public.employees(id,organization_id,employee_code,name,role,branch_id,join_date,status) select value,(select value from rq_ids where key='org'),upper(replace(key,'_','-')),key,'employee',(select value from rq_ids where key='branch'),(select value-30 from rq_days where key='today'),'active' from rq_ids where key in ('emp','emp_two','emp_manager');
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='owner'),true);
select public.link_attendance_employee((select value from rq_ids where key='org'),(select value from rq_ids where key='emp'),(select value from rq_ids where key='worker'),'Fixture employee link');
select public.link_attendance_employee((select value from rq_ids where key='org'),(select value from rq_ids where key='emp_two'),(select value from rq_ids where key='worker_two'),'Fixture second link');
select public.link_attendance_employee((select value from rq_ids where key='org'),(select value from rq_ids where key='emp_manager'),(select value from rq_ids where key='manager'),'Fixture manager own profile');
select public.set_attendance_approver((select value from rq_ids where key='org'),(select value from rq_ids where key='branch'),(select value from rq_ids where key='reviewer'),true,'Fixture reviewer grant');
insert into rq_ids values('template',public.create_shift_template((select value from rq_ids where key='org'),(select value from rq_ids where key='branch'),'All days fixture',540,1020,'{}',10,60,60,720,750,false));
reset role;
insert into public.shift_assignments(organization_id,branch_id,employee_id,template_id,employee_code,employee_name,effective_from,effective_until,created_by) select organization_id,branch_id,id,(select value from rq_ids where key='template'),employee_code,name,(select value-10 from rq_days where key='today'),(select value+10 from rq_days where key='today'),(select value from rq_ids where key='owner') from public.employees where organization_id=(select value from rq_ids where key='org');
insert into public.attendance_sessions(id,organization_id,branch_id,employee_id,check_in_at,check_out_at) values
 ((select value from rq_ids where key='raw'),(select value from rq_ids where key='org'),(select value from rq_ids where key='branch'),(select value from rq_ids where key='emp'),((select value::text from rq_days where key='day')||' 09:00+05')::timestamptz,((select value::text from rq_days where key='day')||' 17:00+05')::timestamptz),
 ((select value from rq_ids where key='open'),(select value from rq_ids where key='org'),(select value from rq_ids where key='branch'),(select value from rq_ids where key='emp_manager'),((select (value+1)::text from rq_days where key='day')||' 09:00+05')::timestamptz,null);
insert into public.attendance_events(organization_id,employee_id,branch_id,session_id,employee_code,employee_name,kind,source,actor_id,reason,request_id,occurred_at)
 select s.organization_id,s.employee_id,s.branch_id,s.id,'EMP','Raw fixture',v.kind,'manual',(select value from rq_ids where key='owner'),'Synthetic raw fixture',gen_random_uuid(),case when v.kind='check_in' then s.check_in_at else s.check_out_at end from public.attendance_sessions s cross join(values('check_in'),('check_out')) v(kind) where s.id=(select value from rq_ids where key='raw');
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='worker'),true);
do $$begin
 if public.attendance_self((select value from rq_ids where key='org'))->>'id'<>(select value::text from rq_ids where key='emp') then raise exception 'FAIL own identity';end if;
 begin perform public.submit_attendance_request((select value from rq_ids where key='org'),(select value from rq_ids where key='branch'),(select value from rq_ids where key='emp_two'),'leave',null,false,null,null,(select value from rq_days where key='today'),(select value from rq_days where key='today'),'personal',gen_random_uuid(),'Other employee spoof');raise exception 'FAIL worker impersonation';exception when insufficient_privilege then null;end;
end$$;
insert into rq_ids values('client',gen_random_uuid());
insert into rq_ids values('correction',public.submit_attendance_request((select value from rq_ids where key='org'),(select value from rq_ids where key='branch'),(select value from rq_ids where key='emp'),'correction',(select value from rq_ids where key='raw'),false,(select value::text||'T09:15' from rq_days where key='day'),(select value::text||'T18:15' from rq_days where key='day'),null,null,null,(select value from rq_ids where key='client'),'Fixture corrected checkout'));
do $$declare result uuid;begin
 result:=public.submit_attendance_request((select value from rq_ids where key='org'),(select value from rq_ids where key='branch'),(select value from rq_ids where key='emp'),'correction',(select value from rq_ids where key='raw'),false,(select value::text||'T09:15' from rq_days where key='day'),(select value::text||'T18:15' from rq_days where key='day'),null,null,null,(select value from rq_ids where key='client'),'Fixture corrected checkout');
 if result<>(select value from rq_ids where key='correction') then raise exception 'FAIL submit retry';end if;
 begin perform public.decide_attendance_request(result,'approved','Worker self approval');raise exception 'FAIL employee approval';exception when insufficient_privilege then null;end;
 begin update public.attendance_requests set status='approved' where id=result;raise exception 'FAIL direct decision';exception when insufficient_privilege then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='manager'),true);
do $$begin
 begin perform public.decide_attendance_request((select value from rq_ids where key='correction'),'approved','Manager without grant');raise exception 'FAIL ungranted manager approval';exception when insufficient_privilege then null;end;
 begin perform public.link_attendance_employee((select value from rq_ids where key='org'),(select value from rq_ids where key='emp'),auth.uid(),'Manager identity escalation');raise exception 'FAIL manager link';exception when insufficient_privilege then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='reviewer'),true);
select public.decide_attendance_request((select value from rq_ids where key='correction'),'approved','Reviewed fixture correction');
select public.decide_attendance_request((select value from rq_ids where key='correction'),'approved','Reviewed fixture correction');
reset role;
do $$declare a public.shift_assignments%rowtype;r jsonb;begin
 if (select count(*) from public.attendance_adjustments where request_id=(select value from rq_ids where key='correction'))<>1 then raise exception 'FAIL double approval';end if;
 if not exists(select 1 from public.attendance_sessions where id=(select value from rq_ids where key='raw') and check_in_at=((select value::text from rq_days where key='day')||' 09:00+05')::timestamptz and check_out_at=((select value::text from rq_days where key='day')||' 17:00+05')::timestamptz) then raise exception 'FAIL raw timestamps changed';end if;
 if (select count(*) from public.attendance_events where session_id=(select value from rq_ids where key='raw'))<>2 then raise exception 'FAIL raw events changed';end if;
 select * into a from public.shift_assignments where employee_id=(select value from rq_ids where key='emp');r:=attendance_private.shift_day(a,(select value from rq_days where key='day'),clock_timestamp());
 if (r->>'recordedMinutes')::integer<>510 or (r->>'sessionCount')::integer<>1 or (r->>'lateMinutes')::integer<>5 then raise exception 'FAIL effective hours duplicate/recalc: %',r;end if;
 begin update public.attendance_adjustments set check_out_at=now();raise exception 'FAIL mutable adjustment';exception when insufficient_privilege then null;end;
end$$;
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='worker'),true);
insert into rq_ids values('stale_one',public.submit_attendance_request((select value from rq_ids where key='org'),(select value from rq_ids where key='branch'),(select value from rq_ids where key='emp'),'correction',(select value from rq_ids where key='raw'),false,(select value::text||'T09:30' from rq_days where key='day'),(select value::text||'T18:30' from rq_days where key='day'),null,null,null,gen_random_uuid(),'Fixture newer revision'));
insert into rq_ids values('stale_two',public.submit_attendance_request((select value from rq_ids where key='org'),(select value from rq_ids where key='branch'),(select value from rq_ids where key='emp'),'correction',(select value from rq_ids where key='raw'),false,(select value::text||'T09:45' from rq_days where key='day'),(select value::text||'T18:45' from rq_days where key='day'),null,null,null,gen_random_uuid(),'Fixture competing revision'));
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='reviewer'),true);
select public.decide_attendance_request((select value from rq_ids where key='stale_one'),'approved','Approve the fresh revision');
do $$begin
 begin perform public.decide_attendance_request((select value from rq_ids where key='stale_two'),'approved','Attempt stale approval');raise exception 'FAIL stale correction accepted';exception when check_violation then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='worker'),true);
select public.decide_attendance_request((select value from rq_ids where key='stale_two'),'withdrawn','Withdraw stale proposal');
insert into rq_ids values('add_request',public.submit_attendance_request((select value from rq_ids where key='org'),(select value from rq_ids where key='branch'),(select value from rq_ids where key='emp'),'correction',null,false,(select (value+1)::text||'T09:00' from rq_days where key='day'),(select (value+1)::text||'T11:00' from rq_days where key='day'),null,null,null,gen_random_uuid(),'Fixture missed session'));
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='reviewer'),true);
select public.decide_attendance_request((select value from rq_ids where key='add_request'),'approved','Verify the missed attendance');
insert into rq_ids select 'added_record',record_id from public.attendance_requests where id=(select value from rq_ids where key='add_request');
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='worker'),true);
insert into rq_ids values('void_request',public.submit_attendance_request((select value from rq_ids where key='org'),(select value from rq_ids where key='branch'),(select value from rq_ids where key='emp'),'correction',(select value from rq_ids where key='added_record'),true,null,null,null,null,null,gen_random_uuid(),'Fixture void duplicate entry'));
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='reviewer'),true);
select public.decide_attendance_request((select value from rq_ids where key='void_request'),'approved','Reviewed void proposal');
reset role;
do $$declare a public.shift_assignments%rowtype;r jsonb;begin
 select * into a from public.shift_assignments where employee_id=(select value from rq_ids where key='emp');r:=attendance_private.shift_day(a,(select value+1 from rq_days where key='day'),clock_timestamp());if (r->>'sessionCount')::integer<>0 then raise exception 'FAIL void still counted';end if;
end$$;
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='worker'),true);
insert into rq_ids values('restore_request',public.submit_attendance_request((select value from rq_ids where key='org'),(select value from rq_ids where key='branch'),(select value from rq_ids where key='emp'),'correction',(select value from rq_ids where key='added_record'),false,(select (value+1)::text||'T09:00' from rq_days where key='day'),(select (value+1)::text||'T11:00' from rq_days where key='day'),null,null,null,gen_random_uuid(),'Restore validated attendance'));
insert into rq_ids values('overlap_correction',public.submit_attendance_request((select value from rq_ids where key='org'),(select value from rq_ids where key='branch'),(select value from rq_ids where key='emp'),'correction',null,false,(select value::text||'T10:00' from rq_days where key='day'),(select value::text||'T11:00' from rq_days where key='day'),null,null,null,gen_random_uuid(),'Overlapping missed session'));
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='reviewer'),true);
select public.decide_attendance_request((select value from rq_ids where key='restore_request'),'approved','Restore as a new revision');
do $$begin
 begin perform public.decide_attendance_request((select value from rq_ids where key='overlap_correction'),'approved','Overlap approval attempt');raise exception 'FAIL overlapping attendance';exception when check_violation then null;end;
end$$;
select public.decide_attendance_request((select value from rq_ids where key='overlap_correction'),'rejected','Overlaps existing attendance');
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='worker_two'),true);
do $$declare r jsonb;begin
 if exists(select 1 from public.attendance_requests where employee_id=(select value from rq_ids where key='emp')) or exists(select 1 from public.attendance_adjustments where employee_id=(select value from rq_ids where key='emp')) then raise exception 'FAIL other employee private requests';end if;
 r:=public.attendance_request_records((select value from rq_ids where key='org'),(select value from rq_ids where key='branch'));if exists(select 1 from jsonb_array_elements(r) v where (v->>'employee_id')::uuid<>(select value from rq_ids where key='emp_two')) then raise exception 'FAIL other employee records';end if;
end$$;
insert into rq_ids values('leave_one',public.submit_attendance_request((select value from rq_ids where key='org'),(select value from rq_ids where key='branch'),(select value from rq_ids where key='emp_two'),'leave',null,false,null,null,(select value from rq_days where key='today'),(select value+2 from rq_days where key='today'),'personal',gen_random_uuid(),'Fixture leave request'));
insert into rq_ids values('leave_overlap',public.submit_attendance_request((select value from rq_ids where key='org'),(select value from rq_ids where key='branch'),(select value from rq_ids where key='emp_two'),'leave',null,false,null,null,(select value+2 from rq_days where key='today'),(select value+3 from rq_days where key='today'),'annual',gen_random_uuid(),'Fixture competing leave'));
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='reviewer'),true);
select public.decide_attendance_request((select value from rq_ids where key='leave_one'),'approved','Approve fixture leave');
do $$begin
 begin perform public.decide_attendance_request((select value from rq_ids where key='leave_overlap'),'approved','Overlap leave approval');raise exception 'FAIL overlapping approved leave';exception when check_violation then null;end;
end$$;
reset role;
do $$declare a public.shift_assignments%rowtype;r jsonb;begin
 select * into a from public.shift_assignments where employee_id=(select value from rq_ids where key='emp_two');r:=attendance_private.shift_day(a,(select value from rq_days where key='today'),clock_timestamp());if r->>'status'<>'approved_leave' or (r->>'recordedMinutes')::integer<>0 then raise exception 'FAIL leave recalculation: %',r;end if;
end$$;
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='owner'),true);
do $$begin
 begin perform public.record_manual_attendance((select value from rq_ids where key='org'),(select value from rq_ids where key='branch'),(select value from rq_ids where key='emp_two'),'check_in',gen_random_uuid(),'Attendance during approved leave');raise exception 'FAIL clockin during full-day leave';exception when check_violation then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='reviewer'),true);
select public.cancel_approved_leave((select value from rq_ids where key='leave_one'),'Return from fixture leave');
select public.cancel_approved_leave((select value from rq_ids where key='leave_one'),'Return from fixture leave');
select public.decide_attendance_request((select value from rq_ids where key='leave_overlap'),'approved','Approve after cancellation');
reset role;
do $$begin if (select count(*) from public.attendance_leave_cancellations where request_id=(select value from rq_ids where key='leave_one'))<>1 then raise exception 'FAIL duplicate leave cancellation';end if;end$$;
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='manager'),true);
insert into rq_ids values('open_correction',public.submit_attendance_request((select value from rq_ids where key='org'),(select value from rq_ids where key='branch'),(select value from rq_ids where key='emp_manager'),'correction',(select value from rq_ids where key='open'),false,(select (value+1)::text||'T09:00' from rq_days where key='day'),(select (value+1)::text||'T17:00' from rq_days where key='day'),null,null,null,gen_random_uuid(),'Fixture missing checkout'));
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='owner'),true);
select public.set_attendance_approver((select value from rq_ids where key='org'),(select value from rq_ids where key='branch'),(select value from rq_ids where key='manager'),true,'Fixture manager review grant');
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='manager'),true);
do $$begin
 begin perform public.decide_attendance_request((select value from rq_ids where key='open_correction'),'approved','Manager self approval');raise exception 'FAIL manager self approval';exception when insufficient_privilege then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='reviewer'),true);
select public.decide_attendance_request((select value from rq_ids where key='open_correction'),'approved','Reviewed missing checkout');
reset role;
do $$begin if not exists(select 1 from public.attendance_sessions where id=(select value from rq_ids where key='open') and check_out_at is null and correction_closed_at is not null) then raise exception 'FAIL original open history lost';end if;end$$;
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='owner'),true);
do $$declare r jsonb;begin
 r:=public.record_manual_attendance((select value from rq_ids where key='org'),(select value from rq_ids where key='branch'),(select value from rq_ids where key='emp_manager'),'check_in',gen_random_uuid(),'New session after corrected close');if not (r->>'ok')::boolean then raise exception 'FAIL correction left operational session blocked: %',r;end if;
 perform public.record_manual_attendance((select value from rq_ids where key='org'),(select value from rq_ids where key='branch'),(select value from rq_ids where key='emp_manager'),'check_out',gen_random_uuid(),'Close fixture session');
end$$;
-- A real checkout occurring while a correction is pending makes the request stale.
reset role;
insert into rq_ids values('stale_raw',gen_random_uuid());
insert into public.attendance_sessions(id,organization_id,branch_id,employee_id,check_in_at) values((select value from rq_ids where key='stale_raw'),(select value from rq_ids where key='org'),(select value from rq_ids where key='branch'),(select value from rq_ids where key='emp_two'),((select (value+1)::text from rq_days where key='day')||' 09:00+05')::timestamptz);
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='worker_two'),true);
insert into rq_ids values('pending_raw_change',public.submit_attendance_request((select value from rq_ids where key='org'),(select value from rq_ids where key='branch'),(select value from rq_ids where key='emp_two'),'correction',(select value from rq_ids where key='stale_raw'),false,(select (value+1)::text||'T09:00' from rq_days where key='day'),(select (value+1)::text||'T17:00' from rq_days where key='day'),null,null,null,gen_random_uuid(),'Pending before real checkout'));
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='owner'),true);
select public.record_manual_attendance((select value from rq_ids where key='org'),(select value from rq_ids where key='branch'),(select value from rq_ids where key='emp_two'),'check_out',gen_random_uuid(),'Real checkout after pending request');
do $$begin
 begin perform public.decide_attendance_request((select value from rq_ids where key='pending_raw_change'),'approved','Try stale original timestamps');raise exception 'FAIL raw checkout race';exception when check_violation then null;end;
end$$;
select public.set_attendance_approver((select value from rq_ids where key='org'),(select value from rq_ids where key='branch'),(select value from rq_ids where key='reviewer'),false,'Fixture reviewer revocation');
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='reviewer'),true);
do $$begin
 begin perform public.decide_attendance_request((select value from rq_ids where key='pending_raw_change'),'rejected','Revoked reviewer attempt');raise exception 'FAIL revoked reviewer';exception when insufficient_privilege then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='outsider'),true);
do $$begin
 if exists(select 1 from public.attendance_requests) or exists(select 1 from public.attendance_adjustments) or exists(select 1 from public.employee_accounts) then raise exception 'FAIL cross-tenant private data';end if;
 begin perform public.decide_attendance_request((select value from rq_ids where key='pending_raw_change'),'rejected','Foreign tenant attempt');raise exception 'FAIL cross-tenant decision';exception when insufficient_privilege then null;end;
end$$;
reset role;
update public.subscriptions set state='expired' where organization_id=(select value from rq_ids where key='org');
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='owner'),true);
do $$begin
 begin perform public.decide_attendance_request((select value from rq_ids where key='pending_raw_change'),'rejected','Expired decision attempt');raise exception 'FAIL expired approval';exception when insufficient_privilege then null;end;
end$$;
select public.link_attendance_employee((select value from rq_ids where key='org'),(select value from rq_ids where key='emp'),null,'Unlink fixture after expiry');
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='worker'),true);
do $$begin if public.attendance_self((select value from rq_ids where key='org')) is not null or exists(select 1 from public.attendance_requests) then raise exception 'FAIL removed employee link';end if;end$$;
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='worker_two'),true);
select public.decide_attendance_request((select value from rq_ids where key='pending_raw_change'),'withdrawn','Withdraw stale request after expiry');
reset role;
rollback;
select 'PASS: ATT-03 self-service isolation, grants, stale/conflicting corrections, immutable originals, effective hours, leave overlap/cancellation and operational closure; fixtures rolled back' as result;
