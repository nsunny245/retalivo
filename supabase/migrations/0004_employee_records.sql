-- HR-01: retained employee profiles. Salary is isolated from ordinary profile storage.
create table public.employees (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.organizations(id),
 employee_code text not null check(length(employee_code) between 2 and 30),
 name text not null check(length(btrim(name)) between 2 and 120),
 contact text not null default '' check(length(contact)<=200),
 role text not null check(role in ('manager','cashier','employee')),
 branch_id uuid not null,
 join_date date not null,
 status text not null default 'active' check(status in ('active','inactive')),
 created_at timestamptz not null default now(), updated_at timestamptz not null default clock_timestamp(),
 unique(organization_id,id), unique(organization_id,employee_code),
 foreign key(organization_id,branch_id) references public.branches(organization_id,id)
);
create index employees_branch_idx on public.employees(organization_id,branch_id);
create table public.employee_salaries (
 organization_id uuid not null, employee_id uuid not null,
 monthly_paisa bigint not null check(monthly_paisa between 0 and 99999999999),
 primary key(organization_id,employee_id),
 foreign key(organization_id,employee_id) references public.employees(organization_id,id)
);
alter table public.employees enable row level security;
alter table public.employee_salaries enable row level security;
revoke all on public.employees,public.employee_salaries from anon,authenticated;
grant select on public.employees,public.employee_salaries to authenticated;
create policy employee_owner_read on public.employees for select to authenticated using(public.is_owner(organization_id));
create policy salary_owner_read on public.employee_salaries for select to authenticated using(public.is_owner(organization_id));

create function public.save_employee(org uuid,employee uuid,expected_version timestamptz,code text,full_name text,contact_details text,staff_role text,branch uuid,joined date,employee_status text,salary_paisa bigint,change_reason text)
returns uuid language plpgsql security definer set search_path='' as $$
declare limit_count integer; existing public.employees%rowtype; result uuid;
begin
 if not public.is_owner(org) then raise exception 'Owner permission required.' using errcode='42501'; end if;
 limit_count:=public.lock_staff_subscription(org);
 if (select count(*) from public.audit_events where organization_id=org and actor_id=auth.uid() and action like 'employee.%' and created_at>now()-interval '1 minute')>=60 then
  raise exception 'Too many employee changes. Please wait a minute.' using errcode='22023';
 end if;
 if code is null or upper(btrim(code)) !~ '^[A-Z0-9][A-Z0-9_-]{1,29}$'
  or full_name is null or length(btrim(full_name)) not between 2 and 120
  or contact_details is null or length(contact_details)>200
  or staff_role is null or staff_role not in ('manager','cashier','employee')
  or joined is null or employee_status is null or employee_status not in ('active','inactive')
  or (salary_paisa is not null and salary_paisa not between 0 and 99999999999) then
  raise exception 'Check the employee ID, name, contact, role, date, status and salary.' using errcode='22023';
 end if;
 if employee is not null then
  select * into existing from public.employees where id=employee and organization_id=org for update;
  if existing.id is null then raise exception 'Employee unavailable.' using errcode='42501'; end if;
  if expected_version is null or expected_version<>existing.updated_at then
   raise exception 'This employee changed. Refresh the page before editing again.' using errcode='22023';
  end if;
  if existing.employee_code<>upper(btrim(code)) then raise exception 'Employee IDs cannot be changed.' using errcode='22023'; end if;
  if change_reason is null or length(btrim(change_reason)) not between 5 and 300 then raise exception 'Give a change reason between 5 and 300 characters.' using errcode='22023'; end if;
 end if;
 -- Retained inactive records can remain in archived branches; active/reassigned records cannot.
 if not exists(select 1 from public.branches b where b.id=branch and b.organization_id=org and
  (b.archived_at is null or (employee_status='inactive' and existing.branch_id=b.id))) then
  raise exception 'Choose an active branch in this organization.' using errcode='42501';
 end if;
 if employee_status='active' and (employee is null or existing.status='inactive') and
  (select count(*) from public.employees where organization_id=org and status='active')>=limit_count then
  raise exception 'Your active employee limit has been reached.' using errcode='23514';
 end if;
 if employee is null then
  if exists(select 1 from public.employees where organization_id=org and employee_code=upper(btrim(code))) then
   raise exception 'An employee already uses this ID. IDs cannot be reused.' using errcode='23505';
  end if;
  insert into public.employees(organization_id,employee_code,name,contact,role,branch_id,join_date,status)
   values(org,upper(btrim(code)),btrim(full_name),btrim(contact_details),staff_role,branch,joined,employee_status) returning id into result;
 else
  result:=employee;
  update public.employees set name=btrim(full_name),contact=btrim(contact_details),role=staff_role,branch_id=branch,join_date=joined,status=employee_status,updated_at=clock_timestamp() where id=result and organization_id=org;
 end if;
 if salary_paisa is null then
  delete from public.employee_salaries where organization_id=org and employee_id=result;
 else
  insert into public.employee_salaries(organization_id,employee_id,monthly_paisa) values(org,result,salary_paisa)
   on conflict(organization_id,employee_id) do update set monthly_paisa=excluded.monthly_paisa;
 end if;
 -- Never duplicate salary or contact details into an audit reason/payload.
 insert into public.audit_events(organization_id,actor_id,action,record_id,reason)
 values(org,auth.uid(),case when employee is null then 'employee.created' when existing.status<>employee_status then 'employee.'||employee_status else 'employee.updated' end,result,case when employee is null then 'Employee profile created' else btrim(change_reason) end);
 return result;
end $$;
revoke all on function public.save_employee(uuid,uuid,timestamptz,text,text,text,text,uuid,date,text,bigint,text) from public,anon;
grant execute on function public.save_employee(uuid,uuid,timestamptz,text,text,text,text,uuid,date,text,bigint,text) to authenticated;
