-- ATT-03: approved overlays; raw events and original session timestamps are retained.
create table public.employee_accounts(
 organization_id uuid not null,employee_id uuid not null,user_id uuid not null,
 primary key(organization_id,employee_id),unique(organization_id,user_id),
 foreign key(organization_id,employee_id) references public.employees(organization_id,id),
 foreign key(organization_id,user_id) references public.memberships(organization_id,user_id) on delete cascade
);
create table public.attendance_approvers(
 organization_id uuid not null,branch_id uuid not null,user_id uuid not null,granted_by uuid not null references auth.users(id),created_at timestamptz not null default now(),
 primary key(organization_id,branch_id,user_id),
 foreign key(organization_id,branch_id) references public.branches(organization_id,id),
 foreign key(organization_id,user_id) references public.memberships(organization_id,user_id) on delete cascade
);
create function public.is_own_employee(org uuid,employee uuid) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.employee_accounts a join public.memberships m on m.organization_id=a.organization_id and m.user_id=a.user_id where a.organization_id=org and a.employee_id=employee and a.user_id=auth.uid())
$$;
create function public.can_approve_attendance(org uuid,branch uuid) returns boolean language sql stable security definer set search_path='' as $$
 select public.is_owner(org) or exists(select 1 from public.attendance_approvers a join public.memberships m on m.organization_id=a.organization_id and m.user_id=a.user_id and m.role='manager' join public.branch_grants g on g.organization_id=a.organization_id and g.user_id=a.user_id and g.branch_id=a.branch_id where a.organization_id=org and a.branch_id=branch and a.user_id=auth.uid())
$$;
revoke all on function public.is_own_employee(uuid,uuid),public.can_approve_attendance(uuid,uuid) from public,anon;
grant execute on function public.is_own_employee(uuid,uuid),public.can_approve_attendance(uuid,uuid) to authenticated;
create table public.attendance_requests(
 id uuid primary key default gen_random_uuid(),organization_id uuid not null,branch_id uuid not null,employee_id uuid not null,
 employee_code text not null,employee_name text not null,request_kind text not null check(request_kind in ('correction','leave')),
 client_key uuid not null,payload_hash text not null,record_id uuid,raw_session_id uuid,base_revision integer not null default 0,
 original_in timestamptz,original_out timestamptz,original_voided boolean not null default false,
 proposed_in timestamptz,proposed_out timestamptz,void_record boolean not null default false,
 leave_from date,leave_until date,leave_type text check(leave_type in ('annual','sick','personal','other')),
 timezone text not null,reason text not null check(length(btrim(reason)) between 5 and 500),
 requested_by uuid not null references auth.users(id),created_at timestamptz not null default now(),
 status text not null default 'pending' check(status in ('pending','approved','rejected','withdrawn')),
 decided_by uuid references auth.users(id),decided_at timestamptz,decision_reason text,
 unique(organization_id,id),unique(organization_id,client_key),
 foreign key(organization_id,employee_id) references public.employees(organization_id,id),foreign key(organization_id,branch_id) references public.branches(organization_id,id),
 foreign key(organization_id,raw_session_id) references public.attendance_sessions(organization_id,id),
 check((status='pending' and decided_by is null and decided_at is null and decision_reason is null) or (status<>'pending' and decided_by is not null and decided_at is not null and length(btrim(decision_reason)) between 5 and 500)),
 check((request_kind='leave' and record_id is null and proposed_in is null and proposed_out is null and not void_record and leave_from is not null and leave_until>=leave_from and leave_until-leave_from<=365 and leave_type is not null) or (request_kind='correction' and record_id is not null and leave_from is null and leave_until is null and leave_type is null and ((void_record and proposed_in is null and proposed_out is null) or (not void_record and proposed_in is not null and proposed_out>proposed_in and proposed_out-proposed_in<=interval '36 hours'))))
);
create index attendance_request_queue on public.attendance_requests(organization_id,branch_id,status,created_at desc);
create index attendance_request_employee_dates on public.attendance_requests(organization_id,employee_id,leave_from,leave_until) where request_kind='leave' and status='approved';
create table public.attendance_adjustments(
 id uuid primary key default gen_random_uuid(),organization_id uuid not null,branch_id uuid not null,employee_id uuid not null,
 record_id uuid not null,raw_session_id uuid,revision integer not null check(revision>0),request_id uuid not null unique,
 employee_code text not null,employee_name text not null,check_in_at timestamptz,check_out_at timestamptz,voided boolean not null,
 shift_snapshot jsonb,approved_by uuid not null references auth.users(id),approved_at timestamptz not null default now(),
 unique(organization_id,record_id,revision),
 foreign key(organization_id,request_id) references public.attendance_requests(organization_id,id),foreign key(organization_id,employee_id) references public.employees(organization_id,id),
 foreign key(organization_id,branch_id) references public.branches(organization_id,id),foreign key(organization_id,raw_session_id) references public.attendance_sessions(organization_id,id),
 check((voided and check_in_at is null and check_out_at is null) or (not voided and check_in_at is not null and check_out_at>check_in_at))
);
create index attendance_events_session_lookup on public.attendance_events(session_id,kind,occurred_at);
create index adjustment_record_latest on public.attendance_adjustments(organization_id,record_id,revision desc);
create table public.attendance_leave_cancellations(
 request_id uuid primary key,organization_id uuid not null,branch_id uuid not null,employee_id uuid not null,
 cancelled_by uuid not null references auth.users(id),cancelled_at timestamptz not null default now(),reason text not null check(length(btrim(reason)) between 5 and 500),
 foreign key(organization_id,request_id) references public.attendance_requests(organization_id,id),foreign key(organization_id,employee_id) references public.employees(organization_id,id),foreign key(organization_id,branch_id) references public.branches(organization_id,id)
);
alter table public.employee_accounts enable row level security;alter table public.attendance_approvers enable row level security;
alter table public.attendance_requests enable row level security;alter table public.attendance_adjustments enable row level security;alter table public.attendance_leave_cancellations enable row level security;
revoke all on public.employee_accounts,public.attendance_approvers,public.attendance_requests,public.attendance_adjustments,public.attendance_leave_cancellations from anon,authenticated;
grant select on public.employee_accounts,public.attendance_approvers,public.attendance_requests,public.attendance_adjustments,public.attendance_leave_cancellations to authenticated;
create policy own_employee_account_read on public.employee_accounts for select to authenticated using(public.is_owner(organization_id) or (user_id=auth.uid() and public.is_member(organization_id)));
create policy approval_grant_read on public.attendance_approvers for select to authenticated using(public.is_owner(organization_id) or (user_id=auth.uid() and public.can_manage_attendance(organization_id,branch_id)));
create policy request_scoped_read on public.attendance_requests for select to authenticated using(public.can_approve_attendance(organization_id,branch_id) or public.is_own_employee(organization_id,employee_id) or (requested_by=auth.uid() and public.can_manage_attendance(organization_id,branch_id)));
create policy adjustment_scoped_read on public.attendance_adjustments for select to authenticated using(public.can_approve_attendance(organization_id,branch_id) or public.is_own_employee(organization_id,employee_id));
create policy leave_cancel_scoped_read on public.attendance_leave_cancellations for select to authenticated using(public.can_approve_attendance(organization_id,branch_id) or public.is_own_employee(organization_id,employee_id));
create policy leave_cancel_requester_read on public.attendance_leave_cancellations for select to authenticated using(exists(select 1 from public.attendance_requests r where r.id=request_id and r.requested_by=auth.uid() and public.can_manage_attendance(r.organization_id,r.branch_id)));
create function attendance_private.request_guard() returns trigger language plpgsql security definer set search_path='' as $$begin
 if TG_OP='DELETE' then raise exception 'Requests must be retained.' using errcode='42501';end if;
 if old.status<>'pending' or new.status='pending' or (to_jsonb(old)-'status'-'decided_by'-'decided_at'-'decision_reason')<>(to_jsonb(new)-'status'-'decided_by'-'decided_at'-'decision_reason') then raise exception 'Only a pending request decision can change.' using errcode='42501';end if;
 return new;
end$$;
create trigger preserve_attendance_request before update or delete on public.attendance_requests for each row execute function attendance_private.request_guard();
create trigger immutable_adjustment before update or delete on public.attendance_adjustments for each row execute function attendance_private.immutable_event();
create trigger immutable_leave_cancellation before update or delete on public.attendance_leave_cancellations for each row execute function attendance_private.immutable_event();
alter table public.attendance_sessions add column correction_closed_at timestamptz;
drop index public.attendance_one_open_session;
create unique index attendance_one_open_session on public.attendance_sessions(organization_id,employee_id) where check_out_at is null and correction_closed_at is null;

create function public.attendance_team_accounts(org uuid,branch uuid) returns table(user_id uuid,email text,role text,employee_id uuid,approval_enabled boolean)
language plpgsql stable security definer set search_path='' as $$begin
 if not public.is_owner(org) then raise exception 'Owner permission required.' using errcode='42501';end if;
 return query select m.user_id,u.email::text,m.role,a.employee_id,exists(select 1 from public.attendance_approvers p where p.organization_id=org and p.branch_id=branch and p.user_id=m.user_id)
 from public.memberships m join auth.users u on u.id=m.user_id and u.email_confirmed_at is not null left join public.employee_accounts a on a.organization_id=m.organization_id and a.user_id=m.user_id
 where m.organization_id=org and (m.role='owner' or exists(select 1 from public.branch_grants g where g.organization_id=org and g.user_id=m.user_id and g.branch_id=branch)) order by u.email;
end$$;
create function public.link_attendance_employee(org uuid,employee uuid,account_user uuid,reason text) returns void
language plpgsql security definer set search_path='' as $$declare e public.employees%rowtype;begin
 if not public.is_owner(org) then raise exception 'Owner permission required.' using errcode='42501';end if;
 perform 1 from public.organizations where id=org for update;
 if reason is null or length(btrim(reason)) not between 5 and 500 then raise exception 'Provide a reason of 5–500 characters.' using errcode='22023';end if;
 select * into e from public.employees where id=employee and organization_id=org;
 if e.id is null then raise exception 'Employee unavailable.' using errcode='42501';end if;
 if account_user is null then delete from public.employee_accounts where organization_id=org and employee_id=employee;
 else
  perform public.lock_staff_subscription(org);
  if not exists(select 1 from public.memberships m join auth.users u on u.id=m.user_id and u.email_confirmed_at is not null where m.organization_id=org and m.user_id=account_user and (m.role='owner' or exists(select 1 from public.branch_grants g where g.organization_id=org and g.user_id=account_user and g.branch_id=e.branch_id))) then raise exception 'Choose a verified team account assigned to this branch.' using errcode='42501';end if;
  if exists(select 1 from public.employee_accounts where organization_id=org and user_id=account_user and employee_id<>employee) then raise exception 'This account is already linked to another employee.' using errcode='23505';end if;
  insert into public.employee_accounts(organization_id,employee_id,user_id) values(org,employee,account_user) on conflict(organization_id,employee_id) do update set user_id=excluded.user_id;
 end if;
 insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(org,auth.uid(),'attendance.employee_account_changed',employee,btrim(reason));
end$$;
create function public.set_attendance_approver(org uuid,branch uuid,manager uuid,enabled boolean,reason text) returns void
language plpgsql security definer set search_path='' as $$begin
 if not public.is_owner(org) then raise exception 'Owner permission required.' using errcode='42501';end if;
 perform 1 from public.organizations where id=org for update;
 if enabled is null or reason is null or length(btrim(reason)) not between 5 and 500 then raise exception 'Provide a valid approval change and reason.' using errcode='22023';end if;
 if enabled then
  perform public.lock_staff_subscription(org);
  if not exists(select 1 from public.memberships m join public.branch_grants g on g.organization_id=m.organization_id and g.user_id=m.user_id where m.organization_id=org and m.user_id=manager and m.role='manager' and g.branch_id=branch) then raise exception 'Choose an assigned branch manager.' using errcode='42501';end if;
  insert into public.attendance_approvers(organization_id,branch_id,user_id,granted_by) values(org,branch,manager,auth.uid()) on conflict do nothing;
 else delete from public.attendance_approvers where organization_id=org and branch_id=branch and user_id=manager;end if;
 insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(org,auth.uid(),'attendance.approval_access_changed',manager,btrim(reason));
end$$;
create function public.attendance_self(org uuid) returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('id',e.id,'name',e.name,'code',e.employee_code,'branchId',e.branch_id,'status',e.status)
 from public.employee_accounts a join public.employees e on e.id=a.employee_id and e.organization_id=a.organization_id join public.memberships m on m.organization_id=a.organization_id and m.user_id=a.user_id where a.organization_id=org and a.user_id=auth.uid()
$$;
create function attendance_private.local_instant(value text,zone text) returns timestamptz language plpgsql stable set search_path='' as $$declare wall timestamp;result timestamptz;begin
 if value is null or value !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}$' then raise exception 'Use a valid local date and time.' using errcode='22023';end if;
 begin wall:=value::timestamp;exception when others then raise exception 'Use a valid local date and time.' using errcode='22023';end;
 if wall::date not between date '2000-01-01' and date '2100-12-31' then raise exception 'Date is outside the supported range.' using errcode='22023';end if;
 result:=wall at time zone zone;
 if (result at time zone zone)<>wall then raise exception 'This local time does not exist due to a timezone change.' using errcode='22023';end if;
 return result;
end$$;
create function attendance_private.resolve_shift(org uuid,branch uuid,employee uuid,stamp timestamptz) returns jsonb
language plpgsql stable security definer set search_path='' as $$declare local_day date;r record;begin
 select (stamp at time zone timezone)::date into local_day from public.organizations where id=org;
 for r in select a.id,d.day,t.name,t.timezone,t.grace_minutes,t.break_paid,b.value from public.shift_assignments a join public.shift_templates t on t.id=a.template_id and t.organization_id=a.organization_id cross join lateral(values(local_day-1),(local_day),(local_day+1)) d(day) cross join lateral(select attendance_private.shift_bounds(t,d.day) value)b
 where a.organization_id=org and a.branch_id=branch and a.employee_id=employee and a.cancelled_at is null and d.day>=a.effective_from and (a.effective_until is null or d.day<=a.effective_until) and not extract(isodow from d.day)::integer=any(t.rest_days) and (b.value->>'valid')::boolean and stamp>=(b.value->>'start')::timestamptz-make_interval(mins=>t.early_minutes) and stamp<(b.value->>'end')::timestamptz order by ((b.value->>'start')::timestamptz<=stamp) desc,(b.value->>'start')::timestamptz desc limit 1 loop
 return jsonb_build_object('assignmentId',r.id,'shiftDate',r.day,'shiftName',r.name,'timezone',r.timezone,'startAt',r.value->'start','endAt',r.value->'end','cutoffAt',r.value->'cutoff','graceMinutes',r.grace_minutes,'breakStartAt',r.value->'breakStart','breakEndAt',r.value->'breakEnd','breakPaid',r.break_paid);
 end loop;return null;
end$$;
create function attendance_private.effective_sessions(org uuid,branch uuid default null)
returns table(record_id uuid,organization_id uuid,branch_id uuid,employee_id uuid,raw_session_id uuid,revision integer,employee_code text,employee_name text,check_in_at timestamptz,check_out_at timestamptz,voided boolean,shift_snapshot jsonb)
language sql stable security definer set search_path='' as $$
 select s.id,s.organization_id,s.branch_id,s.employee_id,s.id,coalesce(a.revision,0),coalesce(a.employee_code,v.employee_code,e.employee_code),coalesce(a.employee_name,v.employee_name,e.name),case when a.id is null then s.check_in_at else a.check_in_at end,case when a.id is null then s.check_out_at else a.check_out_at end,coalesce(a.voided,false),
 case when a.id is not null then a.shift_snapshot when x.session_id is not null then jsonb_build_object('assignmentId',x.assignment_id,'shiftDate',x.shift_date,'shiftName',x.shift_name,'timezone',x.timezone,'startAt',x.scheduled_start,'endAt',x.scheduled_end,'cutoffAt',x.cutoff_at,'graceMinutes',x.grace_minutes,'breakStartAt',x.break_start_at,'breakEndAt',x.break_end_at,'breakPaid',x.break_paid) else null end
 from public.attendance_sessions s join public.employees e on e.id=s.employee_id and e.organization_id=s.organization_id left join public.attendance_shift_sessions x on x.session_id=s.id
 left join lateral(select v.employee_code,v.employee_name from public.attendance_events v where v.session_id=s.id and v.kind='check_in' order by v.occurred_at limit 1)v on true
 left join lateral(select q.* from public.attendance_adjustments q where q.organization_id=s.organization_id and q.record_id=s.id order by q.revision desc limit 1)a on true
 where s.organization_id=org and (branch is null or s.branch_id=branch)
 union all
 select a.record_id,a.organization_id,a.branch_id,a.employee_id,a.raw_session_id,a.revision,a.employee_code,a.employee_name,a.check_in_at,a.check_out_at,a.voided,a.shift_snapshot
 from (select distinct on(q.record_id) q.* from public.attendance_adjustments q where q.organization_id=org and q.raw_session_id is null and (branch is null or q.branch_id=branch) order by q.record_id,q.revision desc)a
$$;
create function attendance_private.on_leave(org uuid,employee uuid,day date) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.attendance_requests r where r.organization_id=org and r.employee_id=employee and r.request_kind='leave' and r.status='approved' and day between r.leave_from and r.leave_until and not exists(select 1 from public.attendance_leave_cancellations c where c.request_id=r.id))
$$;
create function public.attendance_request_records(org uuid,branch uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$declare result jsonb;begin
 if not public.can_manage_attendance(org,branch) and not exists(select 1 from public.employee_accounts a join public.employees e on e.id=a.employee_id and e.organization_id=a.organization_id where a.organization_id=org and a.user_id=auth.uid() and public.is_member(org) and e.branch_id=branch) then raise exception 'Employee or branch access required.' using errcode='42501';end if;
 select coalesce(jsonb_agg(to_jsonb(q) order by q.check_in_at desc nulls last),'[]'::jsonb) into result from(select s.* from attendance_private.effective_sessions(org,branch)s where public.can_manage_attendance(org,branch) or public.is_own_employee(org,s.employee_id) order by s.check_in_at desc nulls last limit 200)q;return result;
end$$;
create function public.attendance_request_access(org uuid,branch uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$begin
 if not public.can_manage_attendance(org,branch) and not exists(select 1 from public.employee_accounts a join public.employees e on e.id=a.employee_id and e.organization_id=a.organization_id where a.organization_id=org and a.user_id=auth.uid() and e.branch_id=branch and public.is_member(org)) then raise exception 'Employee or branch access required.' using errcode='42501';end if;
 return jsonb_build_object('manage',public.can_manage_attendance(org,branch),'approve',public.can_approve_attendance(org,branch),'self',public.attendance_self(org),'operational',exists(select 1 from public.organizations o join public.subscriptions s on s.organization_id=o.id where o.id=org and o.status='active' and s.state in ('trial','active','grace') and s.expires_at>now()));
end$$;
create function public.submit_attendance_request(org uuid,branch uuid,employee uuid,kind text,target_record uuid,is_void boolean,local_in text,local_out text,first_day date,last_day date,category text,client_request uuid,request_reason text) returns uuid
language plpgsql security definer set search_path='' as $$
declare e public.employees%rowtype;current_record record;existing public.attendance_requests%rowtype;zone text;stamp timestamptz:=clock_timestamp();today date;new_in timestamptz;new_out timestamptz;fingerprint text;result uuid;key uuid;
begin
 if not public.can_manage_attendance(org,branch) and not public.is_own_employee(org,employee) then raise exception 'Employee or branch access required.' using errcode='42501';end if;
 perform public.lock_staff_subscription(org);
 select * into e from public.employees where id=employee and organization_id=org;
 if e.id is null or request_reason is null or length(btrim(request_reason)) not between 5 and 500 or client_request is null or kind is null or kind not in ('leave','correction') or is_void is null then raise exception 'Check the request details and reason.' using errcode='22023';end if;
 select timezone into zone from public.organizations where id=org;today:=(stamp at time zone zone)::date;
 if kind='correction' then
  if first_day is not null or last_day is not null or category is not null or (is_void and (target_record is null or local_in is not null or local_out is not null)) then raise exception 'Check the correction fields.' using errcode='22023';end if;
  if not is_void then
   new_in:=attendance_private.local_instant(local_in,zone);new_out:=attendance_private.local_instant(local_out,zone);
   if new_in<stamp-interval '366 days' or new_out>stamp or new_out<=new_in or new_out-new_in>interval '36 hours' then raise exception 'Use past attendance within the last 366 days, with a positive duration of at most 36 hours.' using errcode='22023';end if;
  end if;
 else
  if target_record is not null or is_void or local_in is not null or local_out is not null or first_day is null or last_day is null or first_day<today-366 or first_day>today+366 or last_day<first_day or last_day-first_day>365 or category is null or category not in ('annual','sick','personal','other') then raise exception 'Check the full-day leave dates and category.' using errcode='22023';end if;
 end if;
 if (kind='leave' or target_record is null) and (e.branch_id<>branch or not exists(select 1 from public.branches where id=branch and organization_id=org and archived_at is null)) then raise exception 'Choose the employee’s current active branch.' using errcode='42501';end if;
 if kind='leave' and e.status<>'active' then raise exception 'Leave requests require an active employee.' using errcode='42501';end if;
 fingerprint:=encode(sha256(convert_to(jsonb_build_object('employee',employee,'branch',branch,'kind',kind,'target',target_record,'void',is_void,'in',new_in,'out',new_out,'from',first_day,'until',last_day,'category',category,'reason',btrim(request_reason))::text,'UTF8')),'hex');
 select * into existing from public.attendance_requests where organization_id=org and client_key=client_request;
 if existing.id is not null then
  if existing.requested_by<>auth.uid() or existing.payload_hash<>fingerprint then raise exception 'This request ID has already been used.' using errcode='23505';end if;return existing.id;
 end if;
 if (select count(*) from public.attendance_requests where organization_id=org and requested_by=auth.uid() and created_at>now()-interval '1 minute')>=20 then raise exception 'Too many requests. Wait a minute.' using errcode='22023';end if;
 select * into current_record from attendance_private.effective_sessions(org,branch) s where s.record_id=target_record and s.employee_id=employee;
 if target_record is not null then
  if not found then raise exception 'Attendance record unavailable.' using errcode='42501';end if;
  key:=target_record;
 else key:=case when kind='correction' then gen_random_uuid() else null end;end if;
 insert into public.attendance_requests(organization_id,branch_id,employee_id,employee_code,employee_name,request_kind,client_key,payload_hash,record_id,raw_session_id,base_revision,original_in,original_out,original_voided,proposed_in,proposed_out,void_record,leave_from,leave_until,leave_type,timezone,reason,requested_by)
 values(org,branch,employee,e.employee_code,e.name,kind,client_request,fingerprint,key,case when target_record is not null then current_record.raw_session_id else null end,case when target_record is not null then current_record.revision else 0 end,case when target_record is not null then current_record.check_in_at else null end,case when target_record is not null then current_record.check_out_at else null end,case when target_record is not null then current_record.voided else false end,new_in,new_out,is_void,first_day,last_day,category,zone,btrim(request_reason),auth.uid()) returning id into result;
 insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(org,auth.uid(),'attendance.request_submitted',result,kind||' request submitted');return result;
end$$;
create function attendance_private.leave_overlap_guard() returns trigger language plpgsql security definer set search_path='' as $$begin
 if new.request_kind='leave' and new.status='approved' then
  perform 1 from public.organizations where id=new.organization_id for update;
  if exists(select 1 from public.attendance_requests r where r.id<>new.id and r.organization_id=new.organization_id and r.employee_id=new.employee_id and r.request_kind='leave' and r.status='approved' and daterange(r.leave_from,r.leave_until,'[]')&&daterange(new.leave_from,new.leave_until,'[]') and not exists(select 1 from public.attendance_leave_cancellations c where c.request_id=r.id)) then raise exception 'Approved leave dates overlap an existing approval.' using errcode='23514';end if;
 end if;return new;
end$$;
create trigger approved_leave_overlap before insert or update on public.attendance_requests for each row execute function attendance_private.leave_overlap_guard();
create function public.decide_attendance_request(request uuid,decision text,decision_reason text) returns void
language plpgsql security definer set search_path='' as $$
declare r public.attendance_requests%rowtype;current_record record;latest_revision integer;snapshot jsonb;day date;stamp timestamptz:=clock_timestamp();
begin
 select * into r from public.attendance_requests where id=request;
 if r.id is null then raise exception 'Request unavailable.' using errcode='42501';end if;
 if decision is null or decision not in ('approved','rejected','withdrawn') or decision_reason is null or length(btrim(decide_attendance_request.decision_reason)) not between 5 and 500 then raise exception 'Choose a decision and provide a reason of 5–500 characters.' using errcode='22023';end if;
 if decision='withdrawn' then
  if not public.is_owner(r.organization_id) and not public.is_own_employee(r.organization_id,r.employee_id) and not (r.requested_by=auth.uid() and public.can_manage_attendance(r.organization_id,r.branch_id)) then raise exception 'Request withdrawal permission required.' using errcode='42501';end if;
  perform 1 from public.organizations where id=r.organization_id for update;
 else
  if not public.can_approve_attendance(r.organization_id,r.branch_id) then raise exception 'Attendance approval permission required.' using errcode='42501';end if;
  if not public.is_owner(r.organization_id) and (r.requested_by=auth.uid() or public.is_own_employee(r.organization_id,r.employee_id)) then raise exception 'An owner or another authorized reviewer must decide this request.' using errcode='42501';end if;
  perform public.lock_staff_subscription(r.organization_id);
 end if;
 select * into r from public.attendance_requests where id=request for update;
 if r.status<>'pending' then
  if r.status=decision and r.decided_by=auth.uid() and r.decision_reason=btrim(decide_attendance_request.decision_reason) then return;end if;
  raise exception 'This request has already been decided.' using errcode='23514';
 end if;
 if decision='approved' and r.request_kind='correction' then
  select coalesce(max(revision),0) into latest_revision from public.attendance_adjustments where organization_id=r.organization_id and record_id=r.record_id;
  if r.raw_session_id is not null or r.base_revision>0 then
   select * into current_record from attendance_private.effective_sessions(r.organization_id,r.branch_id) s where s.record_id=r.record_id and s.employee_id=r.employee_id;
   if not found or current_record.revision<>r.base_revision or current_record.check_in_at is distinct from r.original_in or current_record.check_out_at is distinct from r.original_out or current_record.voided is distinct from r.original_voided then raise exception 'Attendance changed after this request. Withdraw it and submit a fresh correction.' using errcode='23514';end if;
  elsif latest_revision<>0 then raise exception 'Attendance changed after this request.' using errcode='23514';end if;
  if not r.void_record then
   if r.proposed_out>stamp then raise exception 'Proposed attendance must be in the past.' using errcode='22023';end if;
   if exists(select 1 from attendance_private.effective_sessions(r.organization_id) s where s.employee_id=r.employee_id and s.record_id<>r.record_id and not s.voided and s.check_in_at<r.proposed_out and coalesce(s.check_out_at,'infinity'::timestamptz)>r.proposed_in) then raise exception 'The correction overlaps another effective attendance record.' using errcode='23514';end if;
   snapshot:=attendance_private.resolve_shift(r.organization_id,r.branch_id,r.employee_id,r.proposed_in);
   day:=coalesce((snapshot->>'shiftDate')::date,(r.proposed_in at time zone r.timezone)::date);
   if attendance_private.on_leave(r.organization_id,r.employee_id,day) then raise exception 'Cancel the approved leave before adding attendance on this shift date.' using errcode='23514';end if;
  end if;
  insert into public.attendance_adjustments(organization_id,branch_id,employee_id,record_id,raw_session_id,revision,request_id,employee_code,employee_name,check_in_at,check_out_at,voided,shift_snapshot,approved_by)
  values(r.organization_id,r.branch_id,r.employee_id,r.record_id,r.raw_session_id,latest_revision+1,r.id,r.employee_code,r.employee_name,r.proposed_in,r.proposed_out,r.void_record,snapshot,auth.uid());
  if r.raw_session_id is not null then update public.attendance_sessions set correction_closed_at=coalesce(correction_closed_at,stamp) where id=r.raw_session_id and organization_id=r.organization_id and check_out_at is null;end if;
 elsif decision='approved' and r.request_kind='leave' then
  if not exists(select 1 from public.employees where id=r.employee_id and organization_id=r.organization_id and branch_id=r.branch_id and status='active') then raise exception 'The employee’s status or branch changed. Submit a fresh request.' using errcode='23514';end if;
  if exists(select 1 from attendance_private.effective_sessions(r.organization_id) s where s.employee_id=r.employee_id and not s.voided and coalesce((s.shift_snapshot->>'shiftDate')::date,(s.check_in_at at time zone r.timezone)::date) between r.leave_from and r.leave_until) then raise exception 'Attendance exists on these leave dates. Correct or void it before approving full-day leave.' using errcode='23514';end if;
 end if;
 update public.attendance_requests set status=decision,decided_by=auth.uid(),decided_at=stamp,decision_reason=btrim(decide_attendance_request.decision_reason) where id=r.id;
 insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(r.organization_id,auth.uid(),'attendance.request_'||decision,r.id,'Request decision recorded with reviewer reason');
end$$;
create function public.cancel_approved_leave(request uuid,cancel_reason text) returns void language plpgsql security definer set search_path='' as $$declare r public.attendance_requests%rowtype;c public.attendance_leave_cancellations%rowtype;begin
 select * into r from public.attendance_requests where id=request;
 if r.id is null or not public.can_approve_attendance(r.organization_id,r.branch_id) then raise exception 'Attendance approval permission required.' using errcode='42501';end if;
 if not public.is_owner(r.organization_id) and (r.requested_by=auth.uid() or public.is_own_employee(r.organization_id,r.employee_id)) then raise exception 'An owner or another reviewer must cancel this leave.' using errcode='42501';end if;
 perform public.lock_staff_subscription(r.organization_id);
 if r.status<>'approved' or r.request_kind<>'leave' or cancel_reason is null or length(btrim(cancel_reason)) not between 5 and 500 then raise exception 'Choose approved leave and provide a cancellation reason.' using errcode='22023';end if;
 select * into c from public.attendance_leave_cancellations where request_id=r.id;
 if c.request_id is not null then
  if c.cancelled_by=auth.uid() and c.reason=btrim(cancel_reason) then return;end if;raise exception 'Leave was already cancelled.' using errcode='23514';end if;
 insert into public.attendance_leave_cancellations(request_id,organization_id,branch_id,employee_id,cancelled_by,reason) values(r.id,r.organization_id,r.branch_id,r.employee_id,auth.uid(),btrim(cancel_reason));
 insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(r.organization_id,auth.uid(),'attendance.leave_cancelled',r.id,'Approved leave cancellation recorded');
end$$;
create function attendance_private.prevent_leave_attendance() returns trigger language plpgsql security definer set search_path='' as $$declare snapshot jsonb;zone text;day date;begin
 snapshot:=attendance_private.resolve_shift(new.organization_id,new.branch_id,new.employee_id,new.check_in_at);
 select timezone into zone from public.organizations where id=new.organization_id;
 day:=coalesce((snapshot->>'shiftDate')::date,(new.check_in_at at time zone zone)::date);
 if attendance_private.on_leave(new.organization_id,new.employee_id,day) then raise exception 'Approved leave covers this shift date. Cancel the leave before recording attendance.' using errcode='23514';end if;return new;
end$$;
create trigger prevent_leave_attendance before insert on public.attendance_sessions for each row execute function attendance_private.prevent_leave_attendance();

-- Operational state respects approved closure, while raw timestamps remain unchanged.
create or replace function attendance_private.record_event(org uuid,branch uuid,employee uuid,event_kind text,request uuid,event_source text,actor uuid,kiosk uuid,event_reason text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare e public.employees%rowtype; previous public.attendance_events%rowtype; session public.attendance_sessions%rowtype; result uuid; stamp timestamptz;
begin
 if event_kind is null or event_kind not in ('check_in','check_out') or request is null then return jsonb_build_object('ok',false,'error','Invalid attendance request.');end if;
 select * into e from public.employees where id=employee and organization_id=org for update;
 if e.id is null then return jsonb_build_object('ok',false,'error','Employee unavailable.');end if;
 select * into previous from public.attendance_events where organization_id=org and request_id=request;
 if previous.id is not null then
  if previous.employee_id<>employee or previous.branch_id<>branch or previous.kind<>event_kind or previous.source<>event_source or previous.actor_id is distinct from actor or previous.kiosk_id is distinct from kiosk or previous.reason is distinct from event_reason then return jsonb_build_object('ok',false,'error','This request ID has already been used.');end if;
  return jsonb_build_object('ok',true,'eventId',previous.id,'kind',previous.kind,'occurredAt',previous.occurred_at,'employeeName',e.name,'replayed',true);
 end if;
 select * into session from public.attendance_sessions where organization_id=org and employee_id=employee and check_out_at is null and correction_closed_at is null for update;
 stamp:=clock_timestamp();
 if event_kind='check_in' then
  if e.status<>'active' or e.branch_id<>branch then return jsonb_build_object('ok',false,'error','An active employee assigned to this branch is required.');end if;
  if session.id is not null then return jsonb_build_object('ok',false,'error','Already checked in. Check out before starting another session.');end if;
  insert into public.attendance_sessions(organization_id,employee_id,branch_id,check_in_at) values(org,employee,branch,stamp) returning id into session.id;
 else
  if session.id is null then return jsonb_build_object('ok',false,'error','No open check-in.');end if;
  if session.branch_id<>branch then return jsonb_build_object('ok',false,'error','Check out at the branch where this session started.');end if;
  update public.attendance_sessions set check_out_at=stamp where id=session.id;
 end if;
 insert into public.attendance_events(organization_id,employee_id,branch_id,session_id,employee_code,employee_name,kind,source,actor_id,kiosk_id,reason,request_id,occurred_at)
 values(org,employee,branch,session.id,e.employee_code,e.name,event_kind,event_source,actor,kiosk,event_reason,request,stamp) returning id into result;
 insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(org,actor,'attendance.'||event_kind,result,case when event_source='manual' then event_reason else 'PIN kiosk attendance' end);
 return jsonb_build_object('ok',true,'eventId',result,'kind',event_kind,'occurredAt',stamp,'employeeName',e.name,'replayed',false);
end$$;

create or replace function attendance_private.protect_open_session() returns trigger language plpgsql security definer set search_path='' as $$begin
 if TG_TABLE_NAME='branches' then
  if old.archived_at is null and new.archived_at is not null and exists(select 1 from public.attendance_sessions where organization_id=old.organization_id and branch_id=old.id and check_out_at is null and correction_closed_at is null) then raise exception 'Close open attendance sessions before archiving this branch.' using errcode='23514';end if;
 else
  if old.branch_id<>new.branch_id and exists(select 1 from public.attendance_sessions where organization_id=old.organization_id and employee_id=old.id and check_out_at is null and correction_closed_at is null) then raise exception 'Close this employee’s attendance session before changing branch.' using errcode='23514';end if;
 end if;return new;
end$$;

create or replace function public.attendance_staff(org uuid,branch uuid) returns table(id uuid,employee_code text,name text,status text,pin_ready boolean)
language plpgsql stable security definer set search_path='' as $$begin
 if not public.can_manage_attendance(org,branch) then raise exception 'Branch attendance permission required.' using errcode='42501'; end if;
 return query select e.id,e.employee_code,e.name,e.status,p.employee_id is not null from public.employees e left join attendance_private.pins p on p.employee_id=e.id where e.organization_id=org and
 (e.branch_id=branch or exists(select 1 from public.attendance_sessions s where s.organization_id=org and s.employee_id=e.id and s.branch_id=branch and s.check_out_at is null and s.correction_closed_at is null)) order by e.name,e.id;
end$$;

-- Reviews consume one effective version per record.
create or replace function attendance_private.shift_day(a public.shift_assignments,day date,as_of timestamptz) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare t public.shift_templates%rowtype;b jsonb;ss timestamptz;se timestamptz;bs timestamptz;be timestamptz;cutoff timestamptz;first_in timestamptz;open_count integer;n integer;worked numeric;scheduled integer;late integer:=0;state text;unmatched boolean;
begin
 select * into t from public.shift_templates where id=a.template_id and organization_id=a.organization_id;
 b:=attendance_private.shift_bounds(t,day);ss:=(b->>'start')::timestamptz;se:=(b->>'end')::timestamptz;bs:=(b->>'breakStart')::timestamptz;be:=(b->>'breakEnd')::timestamptz;cutoff:=(b->>'cutoff')::timestamptz;
 scheduled:=greatest(0,floor(extract(epoch from se-ss)/60)-case when not t.break_paid and bs is not null then floor(extract(epoch from be-bs)/60) else 0 end);
 select count(*),count(*) filter(where s.check_out_at is null or s.check_out_at>as_of),min(s.check_in_at),
 sum(greatest(0,extract(epoch from s.check_out_at-s.check_in_at)-case when not x.break_paid and x.break_start_at is not null then greatest(0,extract(epoch from least(s.check_out_at,x.break_end_at)-greatest(s.check_in_at,x.break_start_at))) else 0 end)/60) filter(where s.check_out_at<=as_of)
 into n,open_count,first_in,worked
 from attendance_private.effective_sessions(a.organization_id,a.branch_id) s
 cross join lateral(select (s.shift_snapshot->>'assignmentId')::uuid assignment_id,(s.shift_snapshot->>'shiftDate')::date shift_date,(s.shift_snapshot->>'breakPaid')::boolean break_paid,(s.shift_snapshot->>'breakStartAt')::timestamptz break_start_at,(s.shift_snapshot->>'breakEndAt')::timestamptz break_end_at)x
 where not s.voided and x.assignment_id=a.id and x.shift_date=day and s.check_in_at<=as_of;
 if first_in is not null then late:=greatest(0,ceil(extract(epoch from first_in-ss)/60)-t.grace_minutes);end if;
 if extract(isodow from day)::integer=any(t.rest_days) then state:='rest_day';scheduled:=0;
 elsif not (b->>'valid')::boolean then state:='timezone_review';
 elsif attendance_private.on_leave(a.organization_id,a.employee_id,day) then state:=case when n>0 then 'leave_conflict' else 'approved_leave' end;
 elsif n=0 then
  select exists(select 1 from attendance_private.effective_sessions(a.organization_id,a.branch_id) s where not s.voided and s.employee_id=a.employee_id and s.check_in_at<=as_of and coalesce(least(s.check_out_at,as_of),as_of)>=ss-make_interval(mins=>t.early_minutes) and s.check_in_at<=cutoff and s.shift_snapshot is null) into unmatched;
  state:=case when unmatched then 'unmatched' when as_of<ss then 'upcoming' when as_of<cutoff then 'pending' else 'absent' end;
 elsif open_count>0 then state:=case when as_of>=cutoff then 'missing_checkout' else 'checked_in' end;
 else state:=case when late>0 then 'late' else 'present' end;end if;
 return jsonb_build_object('assignmentId',a.id,'employeeId',a.employee_id,'employeeCode',a.employee_code,'employeeName',a.employee_name,'shiftName',t.name,'shiftDate',day,'timezone',t.timezone,'startAt',ss,'endAt',se,'cutoffAt',cutoff,'status',state,'lateMinutes',late,'scheduledMinutes',scheduled,'recordedMinutes',case when state='approved_leave' then 0 when state='leave_conflict' then null when n>0 and open_count=0 then floor(worked) else null end,'overtimeMinutes',case when state='approved_leave' then 0 when state='leave_conflict' then null when n>0 and open_count=0 then greatest(0,floor(worked)-scheduled) else null end,'sessionCount',n,'openSessions',open_count,'breakPaid',t.break_paid,'breakStartAt',bs,'breakEndAt',be);
end$$;

create or replace function public.attendance_shift_day(org uuid,branch uuid,day date) returns jsonb
language plpgsql security definer set search_path='' as $$declare zone text;rows jsonb;unplanned jsonb;as_of timestamptz:=clock_timestamp();begin
 if not public.can_manage_attendance(org,branch) then raise exception 'Branch attendance permission required.' using errcode='42501';end if;
 if day is null or day not between date '2000-01-01' and date '2100-12-31' then raise exception 'Choose a valid review date.' using errcode='22023';end if;
 select timezone into zone from public.organizations where id=org;
 select coalesce(jsonb_agg(attendance_private.shift_day(a,day,as_of) order by a.employee_name,a.id),'[]'::jsonb) into rows from public.shift_assignments a where a.organization_id=org and a.branch_id=branch and a.cancelled_at is null and day>=a.effective_from and (a.effective_until is null or day<=a.effective_until);
 select coalesce(jsonb_agg(q.value order by q.stamp desc),'[]'::jsonb) into unplanned from (
 select jsonb_build_object('sessionId',s.record_id,'employeeName',s.employee_name,'employeeCode',s.employee_code,'checkInAt',s.check_in_at,'checkOutAt',s.check_out_at) value,s.check_in_at stamp
 from attendance_private.effective_sessions(org,branch) s
 where not s.voided and (s.check_in_at at time zone zone)::date=day and s.shift_snapshot is null order by s.check_in_at desc limit 100) q;
 return jsonb_build_object('day',day,'timezone',zone,'asOf',as_of,'rows',rows,'unscheduled',unplanned);
end$$;

create function attendance_private.retained_shift_date(org uuid,employee uuid,assignment uuid default null) returns date language sql stable security definer set search_path='' as $$
 select max(q.shift_day_value) from (
 select x.shift_date as shift_day_value from public.attendance_shift_sessions x join public.attendance_sessions s on s.id=x.session_id where s.organization_id=org and s.employee_id=employee and (assignment is null or x.assignment_id=assignment)
 union all select (x.shift_snapshot->>'shiftDate')::date from public.attendance_adjustments x where x.organization_id=org and x.employee_id=employee and (assignment is null or (x.shift_snapshot->>'assignmentId')::uuid=assignment)
 )q
$$;
create or replace function attendance_private.shift_assignment_guard() returns trigger language plpgsql security definer set search_path='' as $$begin
 if TG_OP='DELETE' then raise exception 'Shift history cannot be deleted.' using errcode='42501';end if;
 perform 1 from public.organizations where id=new.organization_id for update;
 if TG_OP='UPDATE' and ((to_jsonb(old)-'effective_until'-'cancelled_at')<>(to_jsonb(new)-'effective_until'-'cancelled_at') or (old.cancelled_at is not null and new.cancelled_at is distinct from old.cancelled_at)) then raise exception 'Schedule identity and start date are immutable.' using errcode='42501';end if;
 if TG_OP='UPDATE' and (exists(select 1 from public.attendance_shift_sessions x where x.assignment_id=old.id and (new.cancelled_at is not null or (new.effective_until is not null and x.shift_date>new.effective_until))) or exists(select 1 from public.attendance_adjustments x where (x.shift_snapshot->>'assignmentId')::uuid=old.id and (new.cancelled_at is not null or (new.effective_until is not null and (x.shift_snapshot->>'shiftDate')::date>new.effective_until)))) then raise exception 'Recorded shift dates cannot be removed from a schedule.' using errcode='23514';end if;
 if not exists(select 1 from public.shift_templates t where t.id=new.template_id and t.organization_id=new.organization_id and t.branch_id=new.branch_id) then raise exception 'Shift template belongs to another branch.' using errcode='23514';end if;
 if new.cancelled_at is null and exists(select 1 from public.shift_assignments a where a.organization_id=new.organization_id and a.employee_id=new.employee_id and a.id<>new.id and a.cancelled_at is null and daterange(a.effective_from,a.effective_until,'[]')&&daterange(new.effective_from,new.effective_until,'[]')) then raise exception 'Employee schedules cannot overlap.' using errcode='23514';end if;
 return new;
end$$;

create or replace function attendance_private.close_employee_schedules() returns trigger language plpgsql security definer set search_path='' as $$declare today date;changed integer;begin
 if (old.status='active' and new.status='inactive') or old.branch_id<>new.branch_id then
  select (clock_timestamp() at time zone timezone)::date into today from public.organizations where id=new.organization_id;
  today:=greatest(today,coalesce(attendance_private.retained_shift_date(new.organization_id,new.id),today));
  update public.shift_assignments set cancelled_at=now() where organization_id=new.organization_id and employee_id=new.id and cancelled_at is null and effective_from>today;
  get diagnostics changed=ROW_COUNT;
  update public.shift_assignments set effective_until=today where organization_id=new.organization_id and employee_id=new.id and cancelled_at is null and effective_from<=today and (effective_until is null or effective_until>today);
  if found or changed>0 then insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(new.organization_id,auth.uid(),'shift.employee_schedule_closed',new.id,'Employee deactivated or branch changed; later schedules stopped');end if;
 end if;return new;
end$$;

create or replace function attendance_private.close_branch_schedules() returns trigger language plpgsql security definer set search_path='' as $$declare today date;a record;keep_through date;changed boolean:=false;begin
 if old.archived_at is null and new.archived_at is not null then
  select (clock_timestamp() at time zone timezone)::date into today from public.organizations where id=new.organization_id;
  for a in select sa.id,sa.employee_id,sa.effective_from,sa.effective_until from public.shift_assignments sa where sa.organization_id=new.organization_id and sa.branch_id=new.id and sa.cancelled_at is null and (sa.effective_until is null or sa.effective_until>today) loop
   keep_through:=greatest(today,coalesce(attendance_private.retained_shift_date(new.organization_id,a.employee_id,a.id),today));
   if a.effective_from>keep_through then update public.shift_assignments set cancelled_at=now() where id=a.id;
   else update public.shift_assignments set effective_until=keep_through where id=a.id;end if;
   changed:=true;
  end loop;
  if changed then insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(new.organization_id,auth.uid(),'shift.branch_schedules_closed',new.id,'Branch archived; later unstarted schedules stopped');end if;
 end if;return new;
end$$;

create or replace function public.assign_employee_shift(org uuid,branch uuid,employee uuid,template uuid,starts_on date,ends_on date,reason text) returns uuid
language plpgsql security definer set search_path='' as $$declare result uuid;e public.employees%rowtype;today date;begin
 if not public.can_manage_attendance(org,branch) then raise exception 'Branch attendance permission required.' using errcode='42501';end if;
 perform public.lock_staff_subscription(org);
 select (clock_timestamp() at time zone timezone)::date into today from public.organizations where id=org;
 if starts_on is null or starts_on<=today or starts_on>today+366 or (ends_on is not null and (ends_on<starts_on or ends_on>date '2100-12-31')) or reason is null or length(btrim(reason)) not between 5 and 300 then raise exception 'Choose tomorrow or a later start within one year, a valid end date, and a reason.' using errcode='22023';end if;
 select * into e from public.employees where id=employee and organization_id=org for update;
 if e.id is null or e.status<>'active' or e.branch_id<>branch or not exists(select 1 from public.branches where id=branch and organization_id=org and archived_at is null) then raise exception 'Choose an active employee at this active branch.' using errcode='42501';end if;
 if starts_on<e.join_date then raise exception 'The schedule cannot start before the employee joins.' using errcode='22023';end if;
 if attendance_private.retained_shift_date(org,employee)>=starts_on then raise exception 'Attendance already exists for this or a later shift date. Keep that schedule and choose a later date.' using errcode='23514';end if;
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

create or replace function public.end_employee_shift(org uuid,branch uuid,employee uuid,last_day date,reason text) returns void
language plpgsql security definer set search_path='' as $$declare today date;begin
 if not public.can_manage_attendance(org,branch) then raise exception 'Branch attendance permission required.' using errcode='42501';end if;
 perform public.lock_staff_subscription(org);
 select (clock_timestamp() at time zone timezone)::date into today from public.organizations where id=org;
 if last_day is null or last_day<today or last_day>today+366 or reason is null or length(btrim(reason)) not between 5 and 300 then raise exception 'Choose today or a later last day and provide a reason.' using errcode='22023';end if;
 if attendance_private.retained_shift_date(org,employee)>last_day then raise exception 'Attendance already exists after the selected last day.' using errcode='23514';end if;
 if not exists(select 1 from public.shift_assignments where organization_id=org and branch_id=branch and employee_id=employee and cancelled_at is null and (effective_until is null or effective_until>last_day)) then raise exception 'No future schedule to end.' using errcode='22023';end if;
 update public.shift_assignments set cancelled_at=now() where organization_id=org and branch_id=branch and employee_id=employee and cancelled_at is null and effective_from>last_day;
 update public.shift_assignments set effective_until=last_day where organization_id=org and branch_id=branch and employee_id=employee and cancelled_at is null and effective_from<=last_day and (effective_until is null or effective_until>last_day);
 insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(org,auth.uid(),'shift.ended',employee,btrim(reason));
end$$;

revoke all on all functions in schema attendance_private from public,anon,authenticated;
revoke all on function public.attendance_team_accounts(uuid,uuid),public.link_attendance_employee(uuid,uuid,uuid,text),public.set_attendance_approver(uuid,uuid,uuid,boolean,text),public.attendance_self(uuid),public.attendance_request_records(uuid,uuid),public.attendance_request_access(uuid,uuid),public.submit_attendance_request(uuid,uuid,uuid,text,uuid,boolean,text,text,date,date,text,uuid,text),public.decide_attendance_request(uuid,text,text),public.cancel_approved_leave(uuid,text) from public,anon;
grant execute on function public.attendance_team_accounts(uuid,uuid),public.link_attendance_employee(uuid,uuid,uuid,text),public.set_attendance_approver(uuid,uuid,uuid,boolean,text),public.attendance_self(uuid),public.attendance_request_records(uuid,uuid),public.attendance_request_access(uuid,uuid),public.submit_attendance_request(uuid,uuid,uuid,text,uuid,boolean,text,text,date,date,text,uuid,text),public.decide_attendance_request(uuid,text,text),public.cancel_approved_leave(uuid,text) to authenticated;
