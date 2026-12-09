-- ATT-02: immutable shift templates, effective-dated schedules, check-in snapshots.
create table public.shift_templates(
 id uuid primary key default gen_random_uuid(),organization_id uuid not null,branch_id uuid not null,
 name text not null check(length(btrim(name)) between 2 and 80),timezone text not null,
 start_minute integer not null check(start_minute between 0 and 1439),end_minute integer not null check(end_minute between 0 and 1439 and end_minute<>start_minute),
 rest_days integer[] not null default '{7}' check(rest_days<@array[1,2,3,4,5,6,7] and cardinality(rest_days)<=6 and array_position(rest_days,null) is null),
 grace_minutes integer not null check(grace_minutes between 0 and 180),cutoff_minutes integer not null check(cutoff_minutes between 0 and 1440),early_minutes integer not null check(early_minutes between 0 and 180),
 break_start integer check(break_start between 0 and 1439),break_end integer check(break_end between 0 and 1439),break_paid boolean not null default false,
 created_at timestamptz not null default now(),archived_at timestamptz,
 unique(organization_id,id),foreign key(organization_id,branch_id) references public.branches(organization_id,id),
 check((break_start is null and break_end is null) or (break_start is not null and break_end is not null and break_start<>break_end and ((break_start-start_minute+1440)%1440)+((break_end-break_start+1440)%1440)<=((end_minute-start_minute+1440)%1440)))
);
create table public.shift_assignments(
 id uuid primary key default gen_random_uuid(),organization_id uuid not null,branch_id uuid not null,employee_id uuid not null,template_id uuid not null,
 employee_code text not null,employee_name text not null,effective_from date not null,effective_until date check(effective_until>=effective_from),
 created_at timestamptz not null default now(),created_by uuid not null references auth.users(id),cancelled_at timestamptz,
 unique(organization_id,id),foreign key(organization_id,branch_id) references public.branches(organization_id,id),
 foreign key(organization_id,employee_id) references public.employees(organization_id,id),foreign key(organization_id,template_id) references public.shift_templates(organization_id,id)
);
create index shift_assignment_employee_dates on public.shift_assignments(organization_id,employee_id,effective_from);
create index shift_template_branch on public.shift_templates(organization_id,branch_id);
create table public.attendance_shift_sessions(
 organization_id uuid not null,branch_id uuid not null,session_id uuid primary key,assignment_id uuid not null,shift_date date not null,
 shift_name text not null,timezone text not null,scheduled_start timestamptz not null,scheduled_end timestamptz not null,cutoff_at timestamptz not null,
 grace_minutes integer not null,break_start_at timestamptz,break_end_at timestamptz,break_paid boolean not null,
 foreign key(organization_id,session_id) references public.attendance_sessions(organization_id,id),
 foreign key(organization_id,assignment_id) references public.shift_assignments(organization_id,id),foreign key(organization_id,branch_id) references public.branches(organization_id,id)
);
create index shift_sessions_assignment_date on public.attendance_shift_sessions(assignment_id,shift_date);
do $$declare t text;begin foreach t in array array['shift_templates','shift_assignments','attendance_shift_sessions'] loop
 execute format('alter table public.%I enable row level security',t);
 execute format('revoke all on public.%I from anon,authenticated',t);
 execute format('grant select on public.%I to authenticated',t);
 execute format('create policy scoped_shift_read on public.%I for select to authenticated using(public.can_manage_attendance(organization_id,branch_id))',t);
end loop;end$$;

create function attendance_private.shift_template_guard() returns trigger language plpgsql security definer set search_path='' as $$begin
 if TG_OP='DELETE' then raise exception 'Shift history cannot be deleted.' using errcode='42501';end if;
 if (to_jsonb(old)-'archived_at')<>(to_jsonb(new)-'archived_at') or (old.archived_at is not null and new.archived_at is distinct from old.archived_at) then raise exception 'Create a new template to change shift rules.' using errcode='42501';end if;return new;
end$$;
create trigger immutable_shift_template before update or delete on public.shift_templates for each row execute function attendance_private.shift_template_guard();
create function attendance_private.shift_assignment_guard() returns trigger language plpgsql security definer set search_path='' as $$begin
 if TG_OP='DELETE' then raise exception 'Shift history cannot be deleted.' using errcode='42501';end if;
 perform 1 from public.organizations where id=new.organization_id for update;
 if TG_OP='UPDATE' and ((to_jsonb(old)-'effective_until'-'cancelled_at')<>(to_jsonb(new)-'effective_until'-'cancelled_at') or (old.cancelled_at is not null and new.cancelled_at is distinct from old.cancelled_at)) then raise exception 'Schedule identity and start date are immutable.' using errcode='42501';end if;
 if TG_OP='UPDATE' and exists(select 1 from public.attendance_shift_sessions x where x.assignment_id=old.id and (new.cancelled_at is not null or (new.effective_until is not null and x.shift_date>new.effective_until))) then raise exception 'Recorded shift dates cannot be removed from a schedule.' using errcode='23514';end if;
 if not exists(select 1 from public.shift_templates t where t.id=new.template_id and t.organization_id=new.organization_id and t.branch_id=new.branch_id) then raise exception 'Shift template belongs to another branch.' using errcode='23514';end if;
 if new.cancelled_at is null and exists(select 1 from public.shift_assignments a where a.organization_id=new.organization_id and a.employee_id=new.employee_id and a.id<>new.id and a.cancelled_at is null and daterange(a.effective_from,a.effective_until,'[]')&&daterange(new.effective_from,new.effective_until,'[]')) then raise exception 'Employee schedules cannot overlap.' using errcode='23514';end if;
 return new;
end$$;
create trigger guard_shift_assignment before insert or update or delete on public.shift_assignments for each row execute function attendance_private.shift_assignment_guard();
create trigger immutable_shift_snapshot before update or delete on public.attendance_shift_sessions for each row execute function attendance_private.immutable_event();

create function public.create_shift_template(org uuid,branch uuid,shift_name text,starts integer,ends integer,rest integer[],grace integer,cutoff integer,early integer,break_from integer,break_to integer,paid_break boolean) returns uuid
language plpgsql security definer set search_path='' as $$declare result uuid;zone text;begin
 if not public.can_manage_attendance(org,branch) then raise exception 'Branch attendance permission required.' using errcode='42501';end if;
 perform public.lock_staff_subscription(org);
 if not exists(select 1 from public.branches where organization_id=org and id=branch and archived_at is null) then raise exception 'Active branch required.' using errcode='42501';end if;
 if shift_name is null or length(btrim(shift_name)) not between 2 and 80 or starts is null or starts not between 0 and 1439 or ends is null or ends not between 0 and 1439 or starts=ends or rest is null or cardinality(rest)>6 or not rest<@array[1,2,3,4,5,6,7] or array_position(rest,null) is not null or grace is null or grace not between 0 and 180 or cutoff is null or cutoff not between 0 and 1440 or early is null or early not between 0 and 180 or paid_break is null then raise exception 'Check shift times, rest days, grace and cutoff.' using errcode='22023';end if;
 if (break_from is null)<>(break_to is null) or (break_from is not null and (break_from not between 0 and 1439 or break_to not between 0 and 1439 or break_from=break_to or ((break_from-starts+1440)%1440)+((break_to-break_from+1440)%1440)>((ends-starts+1440)%1440))) then raise exception 'The break must fall wholly within the shift.' using errcode='22023';end if;
 if (select count(*) from public.audit_events where organization_id=org and actor_id=auth.uid() and action like 'shift.%' and created_at>now()-interval '1 minute')>=30 then raise exception 'Too many schedule changes. Wait a minute.' using errcode='22023';end if;
 select timezone into zone from public.organizations where id=org;
 insert into public.shift_templates(organization_id,branch_id,name,timezone,start_minute,end_minute,rest_days,grace_minutes,cutoff_minutes,early_minutes,break_start,break_end,break_paid)
 values(org,branch,btrim(shift_name),zone,starts,ends,array(select distinct unnest(rest) order by 1),grace,cutoff,early,break_from,break_to,paid_break) returning id into result;
 insert into public.audit_events(organization_id,actor_id,action,record_id) values(org,auth.uid(),'shift.template_created',result);return result;
end$$;
create function public.archive_shift_template(template uuid,reason text) returns void
language plpgsql security definer set search_path='' as $$declare t public.shift_templates%rowtype;begin
 select * into t from public.shift_templates where id=template;
 if t.id is null or not public.can_manage_attendance(t.organization_id,t.branch_id) then raise exception 'Branch attendance permission required.' using errcode='42501';end if;
 perform public.lock_staff_subscription(t.organization_id);
 if reason is null or length(btrim(reason)) not between 5 and 300 then raise exception 'Give a reason of 5–300 characters.' using errcode='22023';end if;
 update public.shift_templates set archived_at=now() where id=template and archived_at is null;
 if found then insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(t.organization_id,auth.uid(),'shift.template_archived',template,btrim(reason));end if;
end$$;
create function public.assign_employee_shift(org uuid,branch uuid,employee uuid,template uuid,starts_on date,ends_on date,reason text) returns uuid
language plpgsql security definer set search_path='' as $$declare result uuid;e public.employees%rowtype;today date;begin
 if not public.can_manage_attendance(org,branch) then raise exception 'Branch attendance permission required.' using errcode='42501';end if;
 perform public.lock_staff_subscription(org);
 select (clock_timestamp() at time zone timezone)::date into today from public.organizations where id=org;
 if starts_on is null or starts_on<=today or starts_on>today+366 or (ends_on is not null and (ends_on<starts_on or ends_on>date '2100-12-31')) or reason is null or length(btrim(reason)) not between 5 and 300 then raise exception 'Choose tomorrow or a later start within one year, a valid end date, and a reason.' using errcode='22023';end if;
 select * into e from public.employees where id=employee and organization_id=org for update;
 if e.id is null or e.status<>'active' or e.branch_id<>branch or not exists(select 1 from public.branches where id=branch and organization_id=org and archived_at is null) then raise exception 'Choose an active employee at this active branch.' using errcode='42501';end if;
 if starts_on<e.join_date then raise exception 'The schedule cannot start before the employee joins.' using errcode='22023';end if;
 if exists(select 1 from public.attendance_shift_sessions x join public.shift_assignments a on a.id=x.assignment_id where a.organization_id=org and a.employee_id=employee and x.shift_date>=starts_on) then raise exception 'Attendance already exists for this or a later shift date. Keep that schedule and choose a later date.' using errcode='23514';end if;
 if not exists(select 1 from public.shift_templates where id=template and organization_id=org and branch_id=branch and archived_at is null) then raise exception 'Choose an available template at this branch.' using errcode='42501';end if;
 if exists(select 1 from public.shift_assignments where organization_id=org and employee_id=employee and cancelled_at is null and (effective_until is null or effective_until>=starts_on) and branch_id<>branch) then raise exception 'End the existing other-branch schedule before assigning this one.' using errcode='23514';end if;
 if (select count(*) from public.audit_events where organization_id=org and actor_id=auth.uid() and action like 'shift.%' and created_at>now()-interval '1 minute')>=30 then raise exception 'Too many schedule changes. Wait a minute.' using errcode='22023';end if;
 -- Explicit replacement from the selected date onward; no automatic resumption after an end date.
 update public.shift_assignments set cancelled_at=now() where organization_id=org and employee_id=employee and cancelled_at is null and effective_from>=starts_on;
 update public.shift_assignments set effective_until=starts_on-1 where organization_id=org and employee_id=employee and cancelled_at is null and effective_from<starts_on and (effective_until is null or effective_until>=starts_on);
 insert into public.shift_assignments(organization_id,branch_id,employee_id,template_id,employee_code,employee_name,effective_from,effective_until,created_by)
 values(org,branch,employee,template,e.employee_code,e.name,starts_on,ends_on,auth.uid()) returning id into result;
 insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(org,auth.uid(),'shift.assigned',result,btrim(reason));return result;
end$$;
create function public.end_employee_shift(org uuid,branch uuid,employee uuid,last_day date,reason text) returns void
language plpgsql security definer set search_path='' as $$declare today date;begin
 if not public.can_manage_attendance(org,branch) then raise exception 'Branch attendance permission required.' using errcode='42501';end if;
 perform public.lock_staff_subscription(org);
 select (clock_timestamp() at time zone timezone)::date into today from public.organizations where id=org;
 if last_day is null or last_day<today or last_day>today+366 or reason is null or length(btrim(reason)) not between 5 and 300 then raise exception 'Choose today or a later last day and provide a reason.' using errcode='22023';end if;
 if exists(select 1 from public.attendance_shift_sessions x join public.shift_assignments a on a.id=x.assignment_id where a.organization_id=org and a.employee_id=employee and x.shift_date>last_day) then raise exception 'Attendance already exists after the selected last day.' using errcode='23514';end if;
 if not exists(select 1 from public.shift_assignments where organization_id=org and branch_id=branch and employee_id=employee and cancelled_at is null and (effective_until is null or effective_until>last_day)) then raise exception 'No future schedule to end.' using errcode='22023';end if;
 update public.shift_assignments set cancelled_at=now() where organization_id=org and branch_id=branch and employee_id=employee and cancelled_at is null and effective_from>last_day;
 update public.shift_assignments set effective_until=last_day where organization_id=org and branch_id=branch and employee_id=employee and cancelled_at is null and effective_from<=last_day and (effective_until is null or effective_until>last_day);
 insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(org,auth.uid(),'shift.ended',employee,btrim(reason));
end$$;

-- Times use the template's retained organization timezone. Nonexistent DST wall times need review.
create function attendance_private.shift_bounds(t public.shift_templates,day date) returns jsonb
language plpgsql stable set search_path='' as $$
declare ls timestamp;le timestamp;lb timestamp;lf timestamp;ss timestamptz;se timestamptz;bs timestamptz;be timestamptz;valid boolean;
begin
 ls:=day::timestamp+make_interval(mins=>t.start_minute);
 le:=day::timestamp+make_interval(mins=>t.start_minute+((t.end_minute-t.start_minute+1440)%1440));
 ss:=ls at time zone t.timezone;se:=le at time zone t.timezone;
 valid:=(ss at time zone t.timezone)=ls and (se at time zone t.timezone)=le and se>ss;
 if t.break_start is not null then
  lb:=ls+make_interval(mins=>(t.break_start-t.start_minute+1440)%1440);
  lf:=lb+make_interval(mins=>(t.break_end-t.break_start+1440)%1440);
  bs:=lb at time zone t.timezone;be:=lf at time zone t.timezone;
  valid:=valid and (bs at time zone t.timezone)=lb and (be at time zone t.timezone)=lf and bs>=ss and be<=se and be>bs;
 end if;
 return jsonb_build_object('start',ss,'end',se,'breakStart',bs,'breakEnd',be,'cutoff',se+make_interval(mins=>t.cutoff_minutes),'valid',valid);
end$$;
create function attendance_private.attach_shift() returns trigger
language plpgsql security definer set search_path='' as $$declare a record;local_day date;b jsonb;begin
 -- Every attendance writer already serializes on the organization; trigger also protects future writers.
 perform 1 from public.organizations where id=new.organization_id for update;
 select (new.check_in_at at time zone timezone)::date into local_day from public.organizations where id=new.organization_id;
 for a in select sa.id,sa.template_id,d.day,t.name,t.timezone,t.grace_minutes,t.break_paid,bounds.value
 from public.shift_assignments sa join public.shift_templates t on t.id=sa.template_id and t.organization_id=sa.organization_id
 cross join lateral (values(local_day-1),(local_day),(local_day+1)) d(day)
 cross join lateral (select attendance_private.shift_bounds(t,d.day) value) bounds
 where sa.organization_id=new.organization_id and sa.employee_id=new.employee_id and sa.branch_id=new.branch_id and sa.cancelled_at is null
 and d.day>=sa.effective_from and (sa.effective_until is null or d.day<=sa.effective_until) and not extract(isodow from d.day)::integer=any(t.rest_days)
 and (bounds.value->>'valid')::boolean and new.check_in_at>=(bounds.value->>'start')::timestamptz-make_interval(mins=>t.early_minutes) and new.check_in_at<(bounds.value->>'end')::timestamptz
 order by ((bounds.value->>'start')::timestamptz<=new.check_in_at) desc,(bounds.value->>'start')::timestamptz desc limit 1 loop
  b:=a.value;
  insert into public.attendance_shift_sessions(organization_id,branch_id,session_id,assignment_id,shift_date,shift_name,timezone,scheduled_start,scheduled_end,cutoff_at,grace_minutes,break_start_at,break_end_at,break_paid)
  values(new.organization_id,new.branch_id,new.id,a.id,a.day,a.name,a.timezone,(b->>'start')::timestamptz,(b->>'end')::timestamptz,(b->>'cutoff')::timestamptz,a.grace_minutes,(b->>'breakStart')::timestamptz,(b->>'breakEnd')::timestamptz,a.break_paid);
 end loop;return new;
end$$;
create trigger attach_attendance_shift after insert on public.attendance_sessions for each row execute function attendance_private.attach_shift();
create function attendance_private.close_employee_schedules() returns trigger language plpgsql security definer set search_path='' as $$declare today date;changed integer;begin
 if (old.status='active' and new.status='inactive') or old.branch_id<>new.branch_id then
  select (clock_timestamp() at time zone timezone)::date into today from public.organizations where id=new.organization_id;
  select greatest(today,coalesce(max(x.shift_date),today)) into today from public.attendance_shift_sessions x join public.attendance_sessions s on s.id=x.session_id where s.organization_id=new.organization_id and s.employee_id=new.id;
  update public.shift_assignments set cancelled_at=now() where organization_id=new.organization_id and employee_id=new.id and cancelled_at is null and effective_from>today;
  get diagnostics changed=ROW_COUNT;
  update public.shift_assignments set effective_until=today where organization_id=new.organization_id and employee_id=new.id and cancelled_at is null and effective_from<=today and (effective_until is null or effective_until>today);
  if found or changed>0 then insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(new.organization_id,auth.uid(),'shift.employee_schedule_closed',new.id,'Employee deactivated or branch changed; later schedules stopped');end if;
 end if;return new;
end$$;
create trigger close_employee_schedules after update on public.employees for each row execute function attendance_private.close_employee_schedules();

create function attendance_private.close_branch_schedules() returns trigger language plpgsql security definer set search_path='' as $$declare today date;a record;keep_through date;changed boolean:=false;begin
 if old.archived_at is null and new.archived_at is not null then
  select (clock_timestamp() at time zone timezone)::date into today from public.organizations where id=new.organization_id;
  for a in select sa.id,sa.effective_from,sa.effective_until from public.shift_assignments sa where sa.organization_id=new.organization_id and sa.branch_id=new.id and sa.cancelled_at is null and (sa.effective_until is null or sa.effective_until>today) loop
   select greatest(today,coalesce(max(x.shift_date),today)) into keep_through from public.attendance_shift_sessions x where x.assignment_id=a.id;
   if a.effective_from>keep_through then update public.shift_assignments set cancelled_at=now() where id=a.id;
   else update public.shift_assignments set effective_until=keep_through where id=a.id;end if;
   changed:=true;
  end loop;
  if changed then insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(new.organization_id,auth.uid(),'shift.branch_schedules_closed',new.id,'Branch archived; later unstarted schedules stopped');end if;
 end if;return new;
end$$;
create trigger close_branch_schedules after update on public.branches for each row execute function attendance_private.close_branch_schedules();

create function attendance_private.shift_day(a public.shift_assignments,day date,as_of timestamptz) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare t public.shift_templates%rowtype;b jsonb;ss timestamptz;se timestamptz;bs timestamptz;be timestamptz;cutoff timestamptz;first_in timestamptz;open_count integer;n integer;worked numeric;scheduled integer;late integer:=0;state text;unmatched boolean;
begin
 select * into t from public.shift_templates where id=a.template_id and organization_id=a.organization_id;
 b:=attendance_private.shift_bounds(t,day);ss:=(b->>'start')::timestamptz;se:=(b->>'end')::timestamptz;bs:=(b->>'breakStart')::timestamptz;be:=(b->>'breakEnd')::timestamptz;cutoff:=(b->>'cutoff')::timestamptz;
 scheduled:=greatest(0,floor(extract(epoch from se-ss)/60)-case when not t.break_paid and bs is not null then floor(extract(epoch from be-bs)/60) else 0 end);
 select count(*),count(*) filter(where s.check_out_at is null or s.check_out_at>as_of),min(s.check_in_at),
 sum(greatest(0,extract(epoch from s.check_out_at-s.check_in_at)-case when not x.break_paid and x.break_start_at is not null then greatest(0,extract(epoch from least(s.check_out_at,x.break_end_at)-greatest(s.check_in_at,x.break_start_at))) else 0 end)/60) filter(where s.check_out_at<=as_of)
 into n,open_count,first_in,worked
 from public.attendance_sessions s join public.attendance_shift_sessions x on x.session_id=s.id and x.organization_id=s.organization_id
 where x.assignment_id=a.id and x.shift_date=day and s.check_in_at<=as_of;
 if first_in is not null then late:=greatest(0,ceil(extract(epoch from first_in-ss)/60)-t.grace_minutes);end if;
 if extract(isodow from day)::integer=any(t.rest_days) then state:='rest_day';scheduled:=0;
 elsif not (b->>'valid')::boolean then state:='timezone_review';
 elsif n=0 then
  select exists(select 1 from public.attendance_sessions s where s.organization_id=a.organization_id and s.branch_id=a.branch_id and s.employee_id=a.employee_id and s.check_in_at<=as_of and coalesce(least(s.check_out_at,as_of),as_of)>=ss-make_interval(mins=>t.early_minutes) and s.check_in_at<=cutoff and not exists(select 1 from public.attendance_shift_sessions x where x.session_id=s.id)) into unmatched;
  state:=case when unmatched then 'unmatched' when as_of<ss then 'upcoming' when as_of<cutoff then 'pending' else 'absent' end;
 elsif open_count>0 then state:=case when as_of>=cutoff then 'missing_checkout' else 'checked_in' end;
 else state:=case when late>0 then 'late' else 'present' end;end if;
 return jsonb_build_object('assignmentId',a.id,'employeeId',a.employee_id,'employeeCode',a.employee_code,'employeeName',a.employee_name,'shiftName',t.name,'shiftDate',day,'timezone',t.timezone,'startAt',ss,'endAt',se,'cutoffAt',cutoff,'status',state,'lateMinutes',late,'scheduledMinutes',scheduled,'recordedMinutes',case when n>0 and open_count=0 then floor(worked) else null end,'overtimeMinutes',case when n>0 and open_count=0 then greatest(0,floor(worked)-scheduled) else null end,'sessionCount',n,'openSessions',open_count,'breakPaid',t.break_paid,'breakStartAt',bs,'breakEndAt',be);
end$$;
create function public.attendance_shift_day(org uuid,branch uuid,day date) returns jsonb
language plpgsql security definer set search_path='' as $$declare zone text;rows jsonb;unplanned jsonb;as_of timestamptz:=clock_timestamp();begin
 if not public.can_manage_attendance(org,branch) then raise exception 'Branch attendance permission required.' using errcode='42501';end if;
 if day is null or day not between date '2000-01-01' and date '2100-12-31' then raise exception 'Choose a valid review date.' using errcode='22023';end if;
 select timezone into zone from public.organizations where id=org;
 select coalesce(jsonb_agg(attendance_private.shift_day(a,day,as_of) order by a.employee_name,a.id),'[]'::jsonb) into rows from public.shift_assignments a where a.organization_id=org and a.branch_id=branch and a.cancelled_at is null and day>=a.effective_from and (a.effective_until is null or day<=a.effective_until);
 select coalesce(jsonb_agg(q.value order by q.stamp desc),'[]'::jsonb) into unplanned from (
 select jsonb_build_object('sessionId',s.id,'employeeName',e.employee_name,'employeeCode',e.employee_code,'checkInAt',s.check_in_at,'checkOutAt',s.check_out_at) value,s.check_in_at stamp
 from public.attendance_sessions s join public.attendance_events e on e.session_id=s.id and e.kind='check_in'
 where s.organization_id=org and s.branch_id=branch and (s.check_in_at at time zone zone)::date=day and not exists(select 1 from public.attendance_shift_sessions x where x.session_id=s.id) order by s.check_in_at desc limit 100) q;
 return jsonb_build_object('day',day,'timezone',zone,'asOf',as_of,'rows',rows,'unscheduled',unplanned);
end$$;
revoke all on all functions in schema attendance_private from public,anon,authenticated;
revoke all on function public.create_shift_template(uuid,uuid,text,integer,integer,integer[],integer,integer,integer,integer,integer,boolean),public.archive_shift_template(uuid,text),public.assign_employee_shift(uuid,uuid,uuid,uuid,date,date,text),public.end_employee_shift(uuid,uuid,uuid,date,text),public.attendance_shift_day(uuid,uuid,date) from public,anon;
grant execute on function public.create_shift_template(uuid,uuid,text,integer,integer,integer[],integer,integer,integer,integer,integer,boolean),public.archive_shift_template(uuid,text),public.assign_employee_shift(uuid,uuid,uuid,uuid,date,date,text),public.end_employee_shift(uuid,uuid,uuid,date,text),public.attendance_shift_day(uuid,uuid,date) to authenticated;
