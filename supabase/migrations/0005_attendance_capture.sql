-- ATT-01. Public events are append-only; credentials and counters are not API-readable.
create schema attendance_private;
revoke all on schema attendance_private from public,anon,authenticated;
create function attendance_private.hash_pin(value text,existing_hash text default null) returns text
language plpgsql security definer set search_path='' as $$
declare crypto_schema text; result text;
begin
 select n.nspname into crypto_schema from pg_catalog.pg_extension e join pg_catalog.pg_namespace n on n.oid=e.extnamespace where e.extname='pgcrypto';
 if crypto_schema is null then raise exception 'pgcrypto is required'; end if;
 if existing_hash is null then
  execute format('select %I.crypt($1,%I.gen_salt(''bf'',10))',crypto_schema,crypto_schema) into result using value;
 else execute format('select %I.crypt($1,$2)',crypto_schema) into result using value,existing_hash; end if;
 return result;
end $$;
create table attendance_private.pins(organization_id uuid not null,employee_id uuid primary key,pin_hash text not null,foreign key(organization_id,employee_id) references public.employees(organization_id,id));
create table attendance_private.kiosks(
 id uuid primary key default gen_random_uuid(),organization_id uuid not null,branch_id uuid not null,
 name text not null check(length(name) between 2 and 80),token_hash text unique not null,
 created_by uuid not null references auth.users(id),created_at timestamptz not null default now(),
 expires_at timestamptz not null default now()+interval '12 hours',revoked_at timestamptz,
 window_start timestamptz not null default now(),attempts integer not null default 0,
 foreign key(organization_id,branch_id) references public.branches(organization_id,id)
);
create table attendance_private.pin_attempts(employee_id uuid primary key references public.employees(id),window_start timestamptz not null,failures integer not null default 0);
alter table attendance_private.pins enable row level security;
alter table attendance_private.kiosks enable row level security;
alter table attendance_private.pin_attempts enable row level security;
revoke all on all tables in schema attendance_private from public,anon,authenticated;
revoke all on all functions in schema attendance_private from public,anon,authenticated;

create function public.can_manage_attendance(org uuid,branch uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.memberships m where m.organization_id=org and m.user_id=auth.uid()
 and (m.role='owner' or (m.role='manager' and exists(select 1 from public.branch_grants g where g.organization_id=org and g.user_id=m.user_id and g.branch_id=branch))))
$$;
revoke all on function public.can_manage_attendance(uuid,uuid) from public,anon;
grant execute on function public.can_manage_attendance(uuid,uuid) to authenticated;
create table public.attendance_sessions(
 id uuid primary key default gen_random_uuid(),organization_id uuid not null,employee_id uuid not null,branch_id uuid not null,
 check_in_at timestamptz not null,check_out_at timestamptz check(check_out_at>=check_in_at),
 unique(organization_id,id),
 foreign key(organization_id,employee_id) references public.employees(organization_id,id),
 foreign key(organization_id,branch_id) references public.branches(organization_id,id)
);
create unique index attendance_one_open_session on public.attendance_sessions(organization_id,employee_id) where check_out_at is null;
create index attendance_sessions_branch_time on public.attendance_sessions(organization_id,branch_id,check_in_at desc);
create table public.attendance_events(
 id uuid primary key default gen_random_uuid(),organization_id uuid not null,employee_id uuid not null,branch_id uuid not null,session_id uuid not null,
 employee_code text not null,employee_name text not null,
 kind text not null check(kind in ('check_in','check_out')),source text not null check(source in ('kiosk','manual')),
 actor_id uuid references auth.users(id),kiosk_id uuid references attendance_private.kiosks(id),reason text,
 request_id uuid not null,occurred_at timestamptz not null,
 foreign key(organization_id,employee_id) references public.employees(organization_id,id),
 foreign key(organization_id,branch_id) references public.branches(organization_id,id),
 foreign key(organization_id,session_id) references public.attendance_sessions(organization_id,id),
 unique(organization_id,request_id),
 check((source='manual' and actor_id is not null and kiosk_id is null and length(reason) between 5 and 300) or (source='kiosk' and kiosk_id is not null and actor_id is null and reason is null))
);
create index attendance_events_branch_time on public.attendance_events(organization_id,branch_id,occurred_at desc);
alter table public.attendance_sessions enable row level security;
alter table public.attendance_events enable row level security;
revoke all on public.attendance_sessions,public.attendance_events from anon,authenticated;
grant select on public.attendance_sessions,public.attendance_events to authenticated;
create policy attendance_session_read on public.attendance_sessions for select to authenticated using(public.can_manage_attendance(organization_id,branch_id));
create policy attendance_event_read on public.attendance_events for select to authenticated using(public.can_manage_attendance(organization_id,branch_id));
create function attendance_private.immutable_event() returns trigger language plpgsql set search_path='' as $$begin raise exception 'Raw attendance events are immutable.' using errcode='42501';end$$;
create trigger immutable_attendance_event before update or delete on public.attendance_events for each row execute function attendance_private.immutable_event();

create function public.attendance_staff(org uuid,branch uuid) returns table(id uuid,employee_code text,name text,status text,pin_ready boolean)
language plpgsql stable security definer set search_path='' as $$begin
 if not public.can_manage_attendance(org,branch) then raise exception 'Branch attendance permission required.' using errcode='42501'; end if;
 return query select e.id,e.employee_code,e.name,e.status,p.employee_id is not null from public.employees e left join attendance_private.pins p on p.employee_id=e.id where e.organization_id=org and
 (e.branch_id=branch or exists(select 1 from public.attendance_sessions s where s.organization_id=org and s.employee_id=e.id and s.branch_id=branch and s.check_out_at is null)) order by e.name,e.id;
end$$;
create function public.set_attendance_pin(org uuid,employee uuid,new_pin text,reason text) returns void
language plpgsql security definer set search_path='' as $$declare e public.employees%rowtype;begin
 if not public.is_owner(org) then raise exception 'Owner permission required.' using errcode='42501';end if;
 perform public.lock_staff_subscription(org);
 if reason is null or length(btrim(reason)) not between 5 and 300 or (new_pin is not null and new_pin !~ '^[0-9]{6,12}$') then raise exception 'Use a 6–12 digit PIN and a reason of 5–300 characters.' using errcode='22023';end if;
 select * into e from public.employees where id=employee and organization_id=org for update;
 if e.id is null then raise exception 'Employee unavailable.' using errcode='42501';end if;
 if (select count(*) from public.audit_events where organization_id=org and actor_id=auth.uid() and action in ('attendance.pin_set','attendance.pin_disabled') and created_at>now()-interval '1 minute')>=20 then raise exception 'Too many PIN changes. Wait a minute.' using errcode='22023';end if;
 if new_pin is null then delete from attendance_private.pins where employee_id=employee;
 else
  if e.status<>'active' then raise exception 'Activate the employee before assigning a PIN.' using errcode='42501';end if;
  insert into attendance_private.pins(organization_id,employee_id,pin_hash) values(org,employee,attendance_private.hash_pin(new_pin)) on conflict(employee_id) do update set pin_hash=excluded.pin_hash;
 end if;
 delete from attendance_private.pin_attempts where employee_id=employee;
 insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(org,auth.uid(),case when new_pin is null then 'attendance.pin_disabled' else 'attendance.pin_set' end,employee,btrim(reason));
end$$;
create function public.register_attendance_kiosk(org uuid,branch uuid,device_name text) returns jsonb
language plpgsql security definer set search_path='' as $$declare token text;result uuid;begin
 if not public.can_manage_attendance(org,branch) then raise exception 'Branch attendance permission required.' using errcode='42501';end if;
 perform public.lock_staff_subscription(org);
 if device_name is null or length(btrim(device_name)) not between 2 and 80 then raise exception 'Name this kiosk using 2–80 characters.' using errcode='22023';end if;
 if not exists(select 1 from public.branches where id=branch and organization_id=org and archived_at is null) then raise exception 'Active branch required.' using errcode='42501';end if;
 if (select count(*) from attendance_private.kiosks where organization_id=org and created_by=auth.uid() and created_at>now()-interval '1 hour')>=10 then raise exception 'Too many kiosk registrations. Try again later.' using errcode='22023';end if;
 token:=replace(gen_random_uuid()::text||gen_random_uuid()::text,'-','');
 insert into attendance_private.kiosks(organization_id,branch_id,name,token_hash,created_by) values(org,branch,btrim(device_name),encode(sha256(convert_to(token,'UTF8')),'hex'),auth.uid()) returning id into result;
 insert into public.audit_events(organization_id,actor_id,action,record_id) values(org,auth.uid(),'attendance.kiosk_registered',result);
 return jsonb_build_object('id',result,'token',token);
end$$;
create function public.attendance_kiosks(org uuid,branch uuid) returns table(id uuid,name text,expires_at timestamptz,revoked_at timestamptz)
language plpgsql stable security definer set search_path='' as $$begin
 if not public.can_manage_attendance(org,branch) then raise exception 'Branch attendance permission required.' using errcode='42501';end if;
 return query select k.id,k.name,k.expires_at,k.revoked_at from attendance_private.kiosks k where k.organization_id=org and k.branch_id=branch order by k.created_at desc limit 50;
end$$;
create function public.revoke_attendance_kiosk(kiosk uuid) returns void
language plpgsql security definer set search_path='' as $$declare k attendance_private.kiosks%rowtype;begin
 select * into k from attendance_private.kiosks where id=kiosk;
 if k.id is null or not public.can_manage_attendance(k.organization_id,k.branch_id) then raise exception 'Branch attendance permission required.' using errcode='42501';end if;
 -- Security revocation remains available when the subscription is expired.
 perform 1 from public.organizations where id=k.organization_id for update;
 update attendance_private.kiosks set revoked_at=now() where id=kiosk and revoked_at is null;
 if found then insert into public.audit_events(organization_id,actor_id,action,record_id) values(k.organization_id,auth.uid(),'attendance.kiosk_revoked',kiosk);end if;
end$$;
create function attendance_private.kiosk_allowed(k attendance_private.kiosks) returns boolean
language sql stable security definer set search_path='' as $$
 select k.revoked_at is null and k.expires_at>now() and exists(
 select 1 from public.organizations o join public.subscriptions s on s.organization_id=o.id
 join public.branches b on b.organization_id=o.id and b.id=k.branch_id
 join public.memberships m on m.organization_id=o.id and m.user_id=k.created_by
 where o.id=k.organization_id and o.status='active' and b.archived_at is null and s.state in ('trial','active','grace') and s.expires_at>now()
 and (m.role='owner' or (m.role='manager' and exists(select 1 from public.branch_grants g where g.organization_id=o.id and g.user_id=m.user_id and g.branch_id=b.id))))
$$;
create function public.attendance_kiosk_context(device_token text) returns jsonb
language plpgsql stable security definer set search_path='' as $$declare k attendance_private.kiosks%rowtype;begin
 if device_token is null or device_token !~ '^[a-f0-9]{64}$' then return null;end if;
 select * into k from attendance_private.kiosks where token_hash=encode(sha256(convert_to(device_token,'UTF8')),'hex');
 if k.id is null or not attendance_private.kiosk_allowed(k) then return null;end if;
 return (select jsonb_build_object('organization',o.name,'branch',b.name,'device',k.name,'timezone',o.timezone,'expiresAt',k.expires_at) from public.organizations o join public.branches b on b.organization_id=o.id and b.id=k.branch_id where o.id=k.organization_id);
end$$;
create function public.end_attendance_kiosk(device_token text) returns void
language plpgsql security definer set search_path='' as $$declare k attendance_private.kiosks%rowtype;begin
 select * into k from attendance_private.kiosks where token_hash=encode(sha256(convert_to(device_token,'UTF8')),'hex');
 if k.id is null then return;end if;
 perform 1 from public.organizations where id=k.organization_id for update;
 update attendance_private.kiosks set revoked_at=now() where id=k.id and revoked_at is null;
 if found then insert into public.audit_events(organization_id,action,record_id,reason) values(k.organization_id,'attendance.kiosk_ended',k.id,'Kiosk session ended on device');end if;
end$$;

-- Callable only by the narrow manual/PIN wrappers. Caller has locked the organization.
create function attendance_private.record_event(org uuid,branch uuid,employee uuid,event_kind text,request uuid,event_source text,actor uuid,kiosk uuid,event_reason text) returns jsonb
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
 select * into session from public.attendance_sessions where organization_id=org and employee_id=employee and check_out_at is null for update;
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
create function public.record_manual_attendance(org uuid,branch uuid,employee uuid,event_kind text,request uuid,reason text) returns jsonb
language plpgsql security definer set search_path='' as $$begin
 if not public.can_manage_attendance(org,branch) then raise exception 'Branch attendance permission required.' using errcode='42501';end if;
 perform public.lock_staff_subscription(org);
 if reason is null or length(btrim(reason)) not between 5 and 300 then raise exception 'A reason of 5–300 characters is required.' using errcode='22023';end if;
 if not exists(select 1 from public.branches where id=branch and organization_id=org and archived_at is null) then raise exception 'Active branch required.' using errcode='42501';end if;
 if (select count(*) from public.audit_events where organization_id=org and actor_id=auth.uid() and action in ('attendance.check_in','attendance.check_out') and created_at>now()-interval '1 minute')>=60 then raise exception 'Too many entries. Wait a minute.' using errcode='22023';end if;
 return attendance_private.record_event(org,branch,employee,event_kind,request,'manual',auth.uid(),null,btrim(reason));
end$$;
create function public.record_kiosk_attendance(device_token text,employee_code text,pin text,event_kind text,request uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare k attendance_private.kiosks%rowtype;e public.employees%rowtype; hash text;attempt attendance_private.pin_attempts%rowtype;
begin
 if device_token is null or device_token !~ '^[a-f0-9]{64}$' then return jsonb_build_object('ok',false,'error','Kiosk authorization required.');end if;
 select * into k from attendance_private.kiosks where token_hash=encode(sha256(convert_to(device_token,'UTF8')),'hex');
 if k.id is null then return jsonb_build_object('ok',false,'error','Kiosk authorization required.');end if;
 perform 1 from public.organizations where id=k.organization_id for update;
 select * into k from attendance_private.kiosks where id=k.id for update;
 if not attendance_private.kiosk_allowed(k) then return jsonb_build_object('ok',false,'error','Kiosk expired or access was revoked. Ask your manager to authorize it again.');end if;
 if k.window_start<=now()-interval '1 minute' then k.attempts:=0;k.window_start:=now();end if;
 if k.attempts>=30 then return jsonb_build_object('ok',false,'error','Too many kiosk attempts. Wait one minute.','limited',true);end if;
 update attendance_private.kiosks set attempts=k.attempts+1,window_start=k.window_start where id=k.id;
 if employee_code is null or length(employee_code)>30 or pin is null or pin !~ '^[0-9]{6,12}$' then return jsonb_build_object('ok',false,'error','Employee ID or PIN is incorrect or unavailable at this branch.');end if;
 select * into e from public.employees where organization_id=k.organization_id and public.employees.employee_code=upper(btrim(record_kiosk_attendance.employee_code)) and public.employees.branch_id=k.branch_id for update;
 if e.id is null then return jsonb_build_object('ok',false,'error','Employee ID or PIN is incorrect or unavailable at this branch.');end if;
 insert into attendance_private.pin_attempts(employee_id,window_start) values(e.id,now()) on conflict(employee_id) do nothing;
 select * into attempt from attendance_private.pin_attempts where employee_id=e.id for update;
 if attempt.window_start<=now()-interval '10 minutes' then attempt.failures:=0;attempt.window_start:=now();end if;
 if attempt.failures>=5 then return jsonb_build_object('ok',false,'error','Too many failed attempts for this employee. Wait ten minutes or ask your owner to reset the PIN.','limited',true);end if;
 select pin_hash into hash from attendance_private.pins where employee_id=e.id;
 if hash is null or e.status<>'active' or e.branch_id<>k.branch_id or attendance_private.hash_pin(pin,hash)<>hash then
  update attendance_private.pin_attempts set failures=attempt.failures+1,window_start=attempt.window_start where employee_id=e.id;
  return jsonb_build_object('ok',false,'error','Employee ID or PIN is incorrect or unavailable at this branch.');
 end if;
 update attendance_private.pin_attempts set failures=0,window_start=now() where employee_id=e.id;
 return attendance_private.record_event(k.organization_id,k.branch_id,e.id,event_kind,request,'kiosk',null,k.id,null);
end$$;
-- No private helper may be called directly, including helpers created after initial revokes.
revoke all on all functions in schema attendance_private from public,anon,authenticated;
revoke all on function public.attendance_staff(uuid,uuid),public.set_attendance_pin(uuid,uuid,text,text),public.register_attendance_kiosk(uuid,uuid,text),public.attendance_kiosks(uuid,uuid),public.revoke_attendance_kiosk(uuid),public.record_manual_attendance(uuid,uuid,uuid,text,uuid,text) from public,anon;
grant execute on function public.attendance_staff(uuid,uuid),public.set_attendance_pin(uuid,uuid,text,text),public.register_attendance_kiosk(uuid,uuid,text),public.attendance_kiosks(uuid,uuid),public.revoke_attendance_kiosk(uuid),public.record_manual_attendance(uuid,uuid,uuid,text,uuid,text) to authenticated;
revoke all on function public.attendance_kiosk_context(text),public.end_attendance_kiosk(text),public.record_kiosk_attendance(text,text,text,text,uuid) from public;
grant execute on function public.attendance_kiosk_context(text),public.end_attendance_kiosk(text),public.record_kiosk_attendance(text,text,text,text,uuid) to anon,authenticated;
create function public.attendance_operational(org uuid,branch uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select public.can_manage_attendance(org,branch) and exists(select 1 from public.organizations o join public.subscriptions s on s.organization_id=o.id join public.branches b on b.organization_id=o.id where o.id=org and b.id=branch and b.archived_at is null and o.status='active' and s.state in ('trial','active','grace') and s.expires_at>now())
$$;
revoke all on function public.attendance_operational(uuid,uuid) from public,anon;
grant execute on function public.attendance_operational(uuid,uuid) to authenticated;
create function attendance_private.protect_open_session() returns trigger language plpgsql security definer set search_path='' as $$begin
 if TG_TABLE_NAME='branches' then
  if old.archived_at is null and new.archived_at is not null and exists(select 1 from public.attendance_sessions where organization_id=old.organization_id and branch_id=old.id and check_out_at is null) then raise exception 'Close open attendance sessions before archiving this branch.' using errcode='23514';end if;
 else
  if old.branch_id<>new.branch_id and exists(select 1 from public.attendance_sessions where organization_id=old.organization_id and employee_id=old.id and check_out_at is null) then raise exception 'Close this employee’s attendance session before changing branch.' using errcode='23514';end if;
 end if;return new;
end$$;
revoke all on function attendance_private.protect_open_session() from public,anon,authenticated;
create trigger branch_open_attendance before update on public.branches for each row execute function attendance_private.protect_open_session();
create trigger employee_open_attendance before update on public.employees for each row execute function attendance_private.protect_open_session();
