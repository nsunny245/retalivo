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

-- Raw fixtures include one resolved day and a missing checkout; seed another branch outside the manager grant.
insert into rq_ids values('branch_two',gen_random_uuid());
insert into public.branches(id,organization_id,name) values((select value from rq_ids where key='branch_two'),(select value from rq_ids where key='org'),'Other branch');
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='owner'),true);
insert into rq_ids values('report_correction',public.submit_attendance_request((select value from rq_ids where key='org'),(select value from rq_ids where key='branch'),(select value from rq_ids where key='emp'),'correction',(select value from rq_ids where key='raw'),false,(select value::text||'T09:15' from rq_days where key='day'),(select value::text||'T18:15' from rq_days where key='day'),null,null,null,gen_random_uuid(),'Report corrected fixture'));
select public.decide_attendance_request((select value from rq_ids where key='report_correction'),'approved','Report fixture approval');
do $$declare r jsonb;row jsonb;begin
 r:=public.attendance_report((select value from rq_ids where key='org'),(select value from rq_ids where key='branch'),(select value from rq_ids where key='emp'),(select value from rq_days where key='day'),(select value from rq_days where key='day'));
 if jsonb_array_length(r->'rows')<>1 then raise exception 'FAIL employee/day filtering';end if;row:=r->'rows'->0;
 if (row->>'recordedMinutes')::integer<>510 or (row->>'overtimeMinutes')::integer<>60 or (row->>'lateMinutes')::integer<>5 or not (row->>'scheduledDay')::boolean then raise exception 'FAIL approved effective report: %',row;end if;
 r:=public.attendance_report((select value from rq_ids where key='org'),null,null,(select value from rq_days where key='day'),(select value+1 from rq_days where key='day'));
 if jsonb_array_length(r->'rows')<>6 then raise exception 'FAIL daily range rows';end if;
 if not exists(select 1 from jsonb_array_elements(r->'rows') x where x->>'employeeId'=(select value::text from rq_ids where key='emp_manager') and x->>'status'='missing_checkout' and x->>'recordedMinutes' is null) then raise exception 'FAIL inferred checkout';end if;
 if not exists(select 1 from jsonb_array_elements(r->'rows') x where x->>'status'='absent' and (x->>'recordedMinutes')::integer=0) then raise exception 'FAIL cutoff absence zero';end if;
 begin perform public.attendance_report((select value from rq_ids where key='org'),null,null,date '2026-01-01',date '2026-02-01');raise exception 'FAIL unbounded report';exception when invalid_parameter_value then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='manager'),true);
do $$declare r jsonb;begin
 r:=public.attendance_report((select value from rq_ids where key='org'),null,null,(select value from rq_days where key='day'),(select value from rq_days where key='day'));
 if jsonb_array_length(r->'rows')<>3 then raise exception 'FAIL assigned manager report';end if;
 begin perform public.attendance_report((select value from rq_ids where key='org'),(select value from rq_ids where key='branch_two'),null,(select value from rq_days where key='day'),(select value from rq_days where key='day'));raise exception 'FAIL cross branch report';exception when insufficient_privilege then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='worker'),true);
do $$begin
 begin perform public.attendance_report((select value from rq_ids where key='org'),null,null,(select value from rq_days where key='day'),(select value from rq_days where key='day'));raise exception 'FAIL employee report';exception when insufficient_privilege then null;end;
 begin perform public.attendance_report_people((select value from rq_ids where key='org'),null);raise exception 'FAIL employee list leak';exception when insufficient_privilege then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='outsider'),true);
do $$begin
 begin perform public.attendance_report((select value from rq_ids where key='org'),null,null,(select value from rq_days where key='day'),(select value from rq_days where key='day'));raise exception 'FAIL other tenant report';exception when insufficient_privilege then null;end;
end$$;
reset role;
-- More than the old 100-session display limit must all reach the report/export source.
insert into public.attendance_sessions(organization_id,branch_id,employee_id,check_in_at,check_out_at)
 select (select value from rq_ids where key='org'),(select value from rq_ids where key='branch'),(select value from rq_ids where key='emp_two'),((select value::text from rq_days where key='day')||' 00:00+05')::timestamptz+make_interval(mins=>i*2),((select value::text from rq_days where key='day')||' 00:01+05')::timestamptz+make_interval(mins=>i*2) from generate_series(0,104) i;
insert into public.attendance_sessions(organization_id,branch_id,employee_id,check_in_at,check_out_at)
 values((select value from rq_ids where key='org'),(select value from rq_ids where key='branch_two'),(select value from rq_ids where key='emp_two'),((select value::text from rq_days where key='day')||' 05:00+05')::timestamptz,((select value::text from rq_days where key='day')||' 06:00+05')::timestamptz);
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='owner'),true);
do $$declare r jsonb;begin
 r:=public.attendance_report((select value from rq_ids where key='org'),(select value from rq_ids where key='branch'),(select value from rq_ids where key='emp_two'),(select value from rq_days where key='day'),(select value from rq_days where key='day'));
 if jsonb_array_length(r->'rows')<>106 or (select sum((x->>'recordedMinutes')::integer) from jsonb_array_elements(r->'rows') x)<>105 then raise exception 'FAIL truncated or duplicated unscheduled report';end if;
 r:=public.attendance_report((select value from rq_ids where key='org'),null,(select value from rq_ids where key='emp_two'),(select value from rq_days where key='day'),(select value from rq_days where key='day'));
 if jsonb_array_length(r->'rows')<>107 then raise exception 'FAIL all branch report';end if;
end$$;
insert into rq_ids values('void_report',public.submit_attendance_request((select value from rq_ids where key='org'),(select value from rq_ids where key='branch'),(select value from rq_ids where key='emp'),'correction',(select value from rq_ids where key='raw'),true,null,null,null,null,null,gen_random_uuid(),'Void report fixture'));
select public.decide_attendance_request((select value from rq_ids where key='void_report'),'approved','Void correction reviewed');
insert into rq_ids values('leave_report',public.submit_attendance_request((select value from rq_ids where key='org'),(select value from rq_ids where key='branch'),(select value from rq_ids where key='emp'),'leave',null,false,null,null,(select value from rq_days where key='day'),(select value from rq_days where key='day'),'personal',gen_random_uuid(),'Report leave fixture'));
select public.decide_attendance_request((select value from rq_ids where key='leave_report'),'approved','Leave fixture reviewed');
do $$declare r jsonb;begin
 r:=public.attendance_report((select value from rq_ids where key='org'),(select value from rq_ids where key='branch'),(select value from rq_ids where key='emp'),(select value from rq_days where key='day'),(select value from rq_days where key='day'));
 if jsonb_array_length(r->'rows')<>1 or r->'rows'->0->>'status'<>'approved_leave' or (r->'rows'->0->>'recordedMinutes')::integer<>0 then raise exception 'FAIL void / approved leave report';end if;
 r:=public.attendance_report((select value from rq_ids where key='org'),null,null,(select value from rq_days where key='day'),(select value+30 from rq_days where key='day'));
 if jsonb_array_length(r->'rows')<>148 or not exists(select 1 from jsonb_array_elements(r->'rows') x where x->>'status'='upcoming') then raise exception 'FAIL 31-day range / upcoming shifts: %',jsonb_array_length(r->'rows');end if;
 if has_function_privilege('anon','public.attendance_report(uuid,uuid,uuid,date,date)','execute') then raise exception 'FAIL anonymous report execute';end if;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='manager'),true);
do $$declare r jsonb;begin
 r:=public.attendance_report((select value from rq_ids where key='org'),null,(select value from rq_ids where key='emp_two'),(select value from rq_days where key='day'),(select value from rq_days where key='day'));
 if jsonb_array_length(r->'rows')<>106 or exists(select 1 from jsonb_array_elements(r->'rows') x where x->>'branchId'=(select value::text from rq_ids where key='branch_two')) then raise exception 'FAIL all-branch manager leak';end if;
end$$;
reset role;
update public.subscriptions set state='expired',expires_at=now()-interval '1 day' where organization_id=(select value from rq_ids where key='org');
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from rq_ids where key='owner'),true);
do $$begin
 if jsonb_array_length(public.attendance_report((select value from rq_ids where key='org'),null,null,(select value from rq_days where key='day'),(select value from rq_days where key='day'))->'rows')<>109 then raise exception 'FAIL expired read access';end if;
end$$;
-- REP-01 uses the same effective attendance after approved correction, void and leave.
do $$declare o uuid:=(select value from rq_ids where key='org');d date:=(select value from rq_days where key='day');a jsonb;r jsonb;minutes numeric;leaves integer;open_rows integer;begin
 a:=public.attendance_report(o,null,null,d,d);r:=public.owner_dashboard(o,null,d,d);
 select coalesce(sum((x->>'recordedMinutes')::numeric),0),count(*)filter(where x->>'status'='approved_leave'),count(*)filter(where x->>'status' in ('missing_checkout','checked_in','timezone_review','unmatched','leave_conflict')) into minutes,leaves,open_rows from jsonb_array_elements(a->'rows')x;
 if (r#>>'{attendance,recordedMinutes}')::numeric<>minutes or (r#>>'{attendance,leaveDays}')::integer<>leaves or(r#>>'{attendance,unresolved}')::integer<>open_rows then raise exception 'FAIL dashboard effective attendance agreement %',r;end if;
end$$;
-- REP-02 full exports use the same approved effective attendance and complete totals.
do $$declare o uuid:=(select value from rq_ids where key='org');d date:=(select value from rq_days where key='day');a jsonb;r jsonb;minutes numeric;begin
 a:=public.attendance_report(o,null,null,d,d);r:=public.operational_report(o,null,'attendance',d,d);
 select coalesce(sum((x->>'recordedMinutes')::numeric),0) into minutes from jsonb_array_elements(a->'rows')x;
 if jsonb_array_length(r->'rows')<>jsonb_array_length(a->'rows') or (r#>>'{totals,recordedMinutes}')::numeric<>minutes then raise exception 'FAIL export effective attendance agreement %',r;end if;
end$$;
reset role;
rollback;
select 'PASS ATT-04 date/employee/branch filters, effective correction totals, no inferred checkout, cutoff absence, tenant/role denial and expired reads; fixtures rolled back' as result;
