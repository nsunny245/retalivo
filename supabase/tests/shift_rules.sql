-- ATT-02 regression. No real staff, credentials or messages; entire transaction rolls back.
begin;
create temporary table sh_ids(key text primary key,value uuid not null);
grant all on sh_ids to authenticated,anon;
insert into sh_ids values('owner',gen_random_uuid()),('manager',gen_random_uuid()),('cashier',gen_random_uuid()),('other',gen_random_uuid());
insert into auth.users(id,email,email_confirmed_at,aud,role) select value,'shift-fixture-'||value::text||'@example.invalid',now(),'authenticated','authenticated' from sh_ids;
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from sh_ids where key='owner'),true);
insert into sh_ids values('org',public.bootstrap_organization('Shift fixtures','Counter','Asia/Karachi'));
insert into sh_ids select 'branch',id from public.branches where organization_id=(select value from sh_ids where key='org');
do $$begin
 begin perform public.create_shift_template((select value from sh_ids where key='org'),(select value from sh_ids where key='branch'),'Expired test',540,1020,array[7],10,60,60,null,null,false);raise exception 'FAIL expired template write';exception when insufficient_privilege then null;end;
end$$;
reset role;
update public.subscriptions set state='active',expires_at=now()+interval '1 day',staff_limit=30,branch_limit=3 where organization_id=(select value from sh_ids where key='org');
set local role authenticated;
insert into sh_ids values('branch_two',public.add_branch((select value from sh_ids where key='org'),'Second counter'));
insert into sh_ids values('day_template',public.create_shift_template((select value from sh_ids where key='org'),(select value from sh_ids where key='branch'),'Day fixture',540,1020,array[7],10,60,60,720,750,false));
insert into sh_ids values('night_template',public.create_shift_template((select value from sh_ids where key='org'),(select value from sh_ids where key='branch'),'Night fixture',1320,360,array[7],10,60,60,120,150,false));
insert into sh_ids values('paid_template',public.create_shift_template((select value from sh_ids where key='org'),(select value from sh_ids where key='branch'),'Paid fixture',540,1020,array[7],0,60,60,720,750,true));
insert into sh_ids values('midnight_template',public.create_shift_template((select value from sh_ids where key='org'),(select value from sh_ids where key='branch'),'Midnight fixture',15,495,array[7],0,60,60,null,null,false));
insert into sh_ids values('other_template',public.create_shift_template((select value from sh_ids where key='org'),(select value from sh_ids where key='branch_two'),'Other branch',540,1020,array[7],0,60,60,null,null,false));
do $$begin
 begin perform public.create_shift_template((select value from sh_ids where key='org'),(select value from sh_ids where key='branch'),'Bad break',1320,360,array[7],10,60,60,1000,1030,false);raise exception 'FAIL outside break';exception when invalid_parameter_value then null;end;
end$$;
reset role;
insert into sh_ids select 'emp_'||label,gen_random_uuid() from unnest(array['day','night','open','absent','partial','paid','midnight','unmatched','split','dst','schedule']) label;
insert into public.employees(id,organization_id,employee_code,name,role,branch_id,join_date,status)
select value,(select value from sh_ids where key='org'),upper(replace(key,'_','-')),key,'employee',(select value from sh_ids where key='branch'),'2026-01-01','active' from sh_ids where key like 'emp_%';
insert into public.memberships(organization_id,user_id,role) values((select value from sh_ids where key='org'),(select value from sh_ids where key='manager'),'manager'),((select value from sh_ids where key='org'),(select value from sh_ids where key='cashier'),'cashier');
insert into public.branch_grants(organization_id,user_id,branch_id) values((select value from sh_ids where key='org'),(select value from sh_ids where key='manager'),(select value from sh_ids where key='branch'));
-- Deterministic fixture dates bypass the public future-only API, as postgres inside this rollback.
insert into public.shift_assignments(organization_id,branch_id,employee_id,template_id,employee_code,employee_name,effective_from,effective_until,created_by)
select e.organization_id,e.branch_id,e.id,(select value from sh_ids where key=case when i.key in ('emp_night','emp_open') then 'night_template' when i.key='emp_paid' then 'paid_template' when i.key='emp_midnight' then 'midnight_template' else 'day_template' end),e.employee_code,e.name,'2030-01-01','2030-01-31',(select value from sh_ids where key='owner')
from public.employees e join sh_ids i on i.value=e.id where i.key in ('emp_day','emp_night','emp_open','emp_absent','emp_partial','emp_paid','emp_midnight','emp_unmatched','emp_split');
insert into sh_ids select 'assignment_'||substr(i.key,5),a.id from public.shift_assignments a join sh_ids i on i.value=a.employee_id where i.key like 'emp_%';
insert into public.attendance_sessions(organization_id,branch_id,employee_id,check_in_at,check_out_at)
select (select value from sh_ids where key='org'),(select value from sh_ids where key='branch'),(select value from sh_ids where key=emp),checkin::timestamptz,checkout::timestamptz from (values
 ('emp_day','2030-01-07 09:10:00+05','2030-01-07 17:30:00+05'),
 ('emp_night','2030-01-07 22:15:00+05','2030-01-08 06:00:00+05'),
 ('emp_open','2030-01-07 22:00:00+05',null),
 ('emp_partial','2030-01-07 12:15:00+05','2030-01-07 12:45:00+05'),
 ('emp_paid','2030-01-07 09:00:00+05','2030-01-07 17:00:00+05'),
 ('emp_split','2030-01-07 09:00:00+05','2030-01-07 12:00:00+05'),
 ('emp_split','2030-01-07 14:00:00+05','2030-01-07 17:00:00+05'),
 ('emp_midnight','2030-01-06 23:30:00+05','2030-01-07 08:15:00+05'),
 ('emp_unmatched','2030-01-07 17:15:00+05','2030-01-07 18:30:00+05')
) data(emp,checkin,checkout);
do $$declare a public.shift_assignments%rowtype;r jsonb;begin
 select * into a from public.shift_assignments where id=(select value from sh_ids where key='assignment_day');
 r:=attendance_private.shift_day(a,'2030-01-07','2030-01-07 18:00:00+05');
 if r->>'status'<>'present' or (r->>'lateMinutes')::integer<>0 or (r->>'recordedMinutes')::integer<>470 or (r->>'overtimeMinutes')::integer<>20 then raise exception 'FAIL day/grace/unpaid/overtime: %',r;end if;
 select * into a from public.shift_assignments where id=(select value from sh_ids where key='assignment_night');
 r:=attendance_private.shift_day(a,'2030-01-07','2030-01-08 07:00:00+05');
 if r->>'status'<>'late' or (r->>'lateMinutes')::integer<>5 or (r->>'recordedMinutes')::integer<>435 then raise exception 'FAIL overnight/late: %',r;end if;
 if not exists(select 1 from public.attendance_shift_sessions where assignment_id=a.id and shift_date='2030-01-07') then raise exception 'FAIL overnight shift date';end if;
 r:=attendance_private.shift_day(a,'2030-01-08','2030-01-08 08:00:00+05');if (r->>'sessionCount')::integer<>0 then raise exception 'FAIL overnight counted twice';end if;
 select * into a from public.shift_assignments where id=(select value from sh_ids where key='assignment_absent');
 r:=attendance_private.shift_day(a,'2030-01-07','2030-01-07 17:59:59+05');if r->>'status'<>'pending' then raise exception 'FAIL premature absence';end if;
 r:=attendance_private.shift_day(a,'2030-01-07','2030-01-07 18:00:00+05');if r->>'status'<>'absent' then raise exception 'FAIL absence cutoff';end if;
 r:=attendance_private.shift_day(a,'2030-01-06','2030-01-07 18:00:00+05');if r->>'status'<>'rest_day' then raise exception 'FAIL Sunday rest';end if;
 select * into a from public.shift_assignments where id=(select value from sh_ids where key='assignment_open');
 r:=attendance_private.shift_day(a,'2030-01-07','2030-01-08 06:59:59+05');if r->>'status'<>'checked_in' or r->>'recordedMinutes' is not null then raise exception 'FAIL open before cutoff';end if;
 r:=attendance_private.shift_day(a,'2030-01-07','2030-01-08 07:00:00+05');if r->>'status'<>'missing_checkout' or r->>'recordedMinutes' is not null or r->>'overtimeMinutes' is not null then raise exception 'FAIL inferred open hours';end if;
 select * into a from public.shift_assignments where id=(select value from sh_ids where key='assignment_partial');r:=attendance_private.shift_day(a,'2030-01-07','2030-01-07 19:00:00+05');if (r->>'recordedMinutes')::integer<>15 then raise exception 'FAIL partial break overlap: %',r;end if;
 select * into a from public.shift_assignments where id=(select value from sh_ids where key='assignment_paid');r:=attendance_private.shift_day(a,'2030-01-07','2030-01-07 19:00:00+05');if (r->>'recordedMinutes')::integer<>480 then raise exception 'FAIL paid break';end if;
 select * into a from public.shift_assignments where id=(select value from sh_ids where key='assignment_split');r:=attendance_private.shift_day(a,'2030-01-07','2030-01-07 19:00:00+05');if (r->>'recordedMinutes')::integer<>360 or (r->>'sessionCount')::integer<>2 then raise exception 'FAIL split-session break deduction';end if;
 if not exists(select 1 from public.attendance_shift_sessions where assignment_id=(select value from sh_ids where key='assignment_midnight') and shift_date='2030-01-07') then raise exception 'FAIL early next-day attribution';end if;
 select * into a from public.shift_assignments where id=(select value from sh_ids where key='assignment_unmatched');r:=attendance_private.shift_day(a,'2030-01-07','2030-01-07 19:00:00+05');if r->>'status'<>'unmatched' then raise exception 'FAIL unmatched false absence';end if;
 begin update public.shift_templates set grace_minutes=99 where id=(select value from sh_ids where key='night_template');raise exception 'FAIL changed historical rules';exception when insufficient_privilege then null;end;
 begin update public.shift_assignments set cancelled_at=now() where id=(select value from sh_ids where key='assignment_night');raise exception 'FAIL cancelled recorded date';exception when check_violation then null;end;
 begin update public.attendance_shift_sessions set shift_date='2030-01-08' where assignment_id=(select value from sh_ids where key='assignment_night');raise exception 'FAIL snapshot change';exception when insufficient_privilege then null;end;
end$$;
-- DST gap flagged instead of silently shifting start/inferring absence; fallback is standard time.
insert into sh_ids values('dst_template',gen_random_uuid());
insert into public.shift_templates(id,organization_id,branch_id,name,timezone,start_minute,end_minute,rest_days,grace_minutes,cutoff_minutes,early_minutes)
values((select value from sh_ids where key='dst_template'),(select value from sh_ids where key='org'),(select value from sh_ids where key='branch'),'DST fixture','America/New_York',150,300,'{}',0,60,60);
insert into public.shift_assignments(organization_id,branch_id,employee_id,template_id,employee_code,employee_name,effective_from,effective_until,created_by)
values((select value from sh_ids where key='org'),(select value from sh_ids where key='branch'),(select value from sh_ids where key='emp_dst'),(select value from sh_ids where key='dst_template'),'EMP-DST','DST fixture','2027-03-14','2027-03-14',(select value from sh_ids where key='owner'));
do $$declare a public.shift_assignments%rowtype;t public.shift_templates%rowtype;r jsonb;begin
 select * into a from public.shift_assignments where employee_id=(select value from sh_ids where key='emp_dst');r:=attendance_private.shift_day(a,'2027-03-14','2027-03-15 00:00:00Z');if r->>'status'<>'timezone_review' then raise exception 'FAIL DST gap absence';end if;
 select * into t from public.shift_templates where id=(select value from sh_ids where key='dst_template');t.start_minute:=90;t.end_minute:=210;r:=attendance_private.shift_bounds(t,'2027-11-07');if (r->>'start')::timestamptz<>'2027-11-07 06:30:00Z'::timestamptz then raise exception 'FAIL fallback standard-time policy';end if;
end$$;
-- Public lifecycle operations are future-only, tenant/branch scoped, audited and non-overlapping.
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from sh_ids where key='owner'),true);
insert into sh_ids values('business_assignment',public.assign_employee_shift((select value from sh_ids where key='org'),(select value from sh_ids where key='branch'),(select value from sh_ids where key='emp_schedule'),(select value from sh_ids where key='day_template'),(now() at time zone 'Asia/Karachi')::date+1,null,'Fixture initial schedule'));
do $$declare today date:=(now() at time zone 'Asia/Karachi')::date;org uuid:=(select value from sh_ids where key='org');branch uuid:=(select value from sh_ids where key='branch');emp uuid:=(select value from sh_ids where key='emp_schedule');begin
 begin perform public.assign_employee_shift(org,branch,emp,(select value from sh_ids where key='day_template'),today,null,'Retroactive test');raise exception 'FAIL today assignment';exception when invalid_parameter_value then null;end;
 begin perform public.assign_employee_shift(org,branch,emp,(select value from sh_ids where key='other_template'),today+1,null,'Other branch template');raise exception 'FAIL other branch template';exception when insufficient_privilege then null;end;
 begin insert into public.shift_templates(organization_id,branch_id,name,timezone,start_minute,end_minute,grace_minutes,cutoff_minutes,early_minutes) values(org,branch,'Direct write','UTC',1,2,0,0,0);raise exception 'FAIL direct insert';exception when insufficient_privilege then null;end;
 perform public.assign_employee_shift(org,branch,emp,(select value from sh_ids where key='night_template'),today+3,null,'Fixture replacement');
 if not exists(select 1 from public.shift_assignments where id=(select value from sh_ids where key='business_assignment') and effective_until=today+2) then raise exception 'FAIL previous schedule end';end if;
 perform public.end_employee_shift(org,branch,emp,today+1,'Fixture stop future schedule');
 if not exists(select 1 from public.shift_assignments where employee_id=emp and effective_from=today+3 and cancelled_at is not null) then raise exception 'FAIL future cancellation retained';end if;
 if not exists(select 1 from public.audit_events where record_id=emp and action='shift.ended') then raise exception 'FAIL end audit';end if;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from sh_ids where key='manager'),true);
do $$declare r jsonb;begin
 perform public.create_shift_template((select value from sh_ids where key='org'),(select value from sh_ids where key='branch'),'Manager allowed template',540,1020,'{}',0,60,60,null,null,false);
 r:=public.attendance_shift_day((select value from sh_ids where key='org'),(select value from sh_ids where key='branch'),'2030-01-07');if jsonb_array_length(r->'rows')<>9 then raise exception 'FAIL manager review';end if;
 begin perform public.attendance_shift_day((select value from sh_ids where key='org'),(select value from sh_ids where key='branch_two'),'2030-01-07');raise exception 'FAIL foreign branch review';exception when insufficient_privilege then null;end;
 begin perform public.create_shift_template((select value from sh_ids where key='org'),(select value from sh_ids where key='branch_two'),'Manager attack',540,1020,'{}',0,0,0,null,null,false);raise exception 'FAIL foreign branch mutation';exception when insufficient_privilege then null;end;
 if exists(select 1 from public.shift_templates where branch_id=(select value from sh_ids where key='branch_two')) then raise exception 'FAIL template branch RLS';end if;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from sh_ids where key='cashier'),true);
do $$begin
 if exists(select 1 from public.shift_templates) or exists(select 1 from public.shift_assignments) or exists(select 1 from public.attendance_shift_sessions) then raise exception 'FAIL cashier shift read';end if;
 begin perform public.attendance_shift_day((select value from sh_ids where key='org'),(select value from sh_ids where key='branch'),'2030-01-07');raise exception 'FAIL cashier review';exception when insufficient_privilege then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from sh_ids where key='other'),true);
do $$begin
 if exists(select 1 from public.shift_templates) or exists(select 1 from public.shift_assignments) or exists(select 1 from public.attendance_shift_sessions) then raise exception 'FAIL tenant shift read';end if;
 begin perform public.attendance_shift_day((select value from sh_ids where key='org'),(select value from sh_ids where key='branch'),'2030-01-07');raise exception 'FAIL tenant review';exception when insufficient_privilege then null;end;
end$$;
reset role;
-- Deactivation stops future unstarted schedules while preserving captured overnight dates.
update public.employees set status='inactive' where id=(select value from sh_ids where key='emp_schedule');
do $$begin if exists(select 1 from public.shift_assignments where employee_id=(select value from sh_ids where key='emp_schedule') and cancelled_at is null and effective_from>(now() at time zone 'Asia/Karachi')::date) then raise exception 'FAIL deactivation schedule cleanup';end if;end$$;
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from sh_ids where key='owner'),true);
select public.archive_shift_template((select value from sh_ids where key='day_template'),'Archive fixture rules');
do $$begin
 if not exists(select 1 from public.shift_templates where id=(select value from sh_ids where key='day_template') and archived_at is not null) then raise exception 'FAIL template archive';end if;
 if not exists(select 1 from public.attendance_shift_sessions where assignment_id=(select value from sh_ids where key='assignment_day')) then raise exception 'FAIL archive lost snapshot';end if;
end$$;
reset role;
insert into public.employees(organization_id,employee_code,name,role,branch_id,join_date,status) values((select value from sh_ids where key='org'),'BRANCH-EMP','Archived branch fixture','employee',(select value from sh_ids where key='branch_two'),'2026-01-01','active');
insert into public.shift_assignments(organization_id,branch_id,employee_id,template_id,employee_code,employee_name,effective_from,created_by)
select organization_id,branch_id,id,(select value from sh_ids where key='other_template'),employee_code,name,(now() at time zone 'Asia/Karachi')::date+1,(select value from sh_ids where key='owner') from public.employees where organization_id=(select value from sh_ids where key='org') and employee_code='BRANCH-EMP';
update public.branches set archived_at=now() where id=(select value from sh_ids where key='branch_two');
do $$begin if exists(select 1 from public.shift_assignments where branch_id=(select value from sh_ids where key='branch_two') and cancelled_at is null) then raise exception 'FAIL archived branch future absences';end if;end$$;
update public.organizations set status='suspended' where id=(select value from sh_ids where key='org');
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from sh_ids where key='owner'),true);
do $$begin
 perform public.attendance_shift_day((select value from sh_ids where key='org'),(select value from sh_ids where key='branch'),'2030-01-07');
 begin perform public.archive_shift_template((select value from sh_ids where key='day_template'),'Suspended archive attempt');raise exception 'FAIL suspended shift mutation';exception when insufficient_privilege then null;end;
end$$;
reset role;
rollback;
select 'PASS: ATT-02 overnight dates, grace, cutoff, breaks, rest days, DST, snapshots, future-only lifecycle, RLS and suspension; fixtures rolled back' as result;
