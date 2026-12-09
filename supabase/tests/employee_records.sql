-- Rollback-only HR fixtures. No passwords, real employees or outbound email.
begin;
create temporary table hr_ids(key text primary key,value uuid not null);
insert into hr_ids values('owner_a',gen_random_uuid()),('owner_b',gen_random_uuid()),('manager',gen_random_uuid());
grant all on hr_ids to authenticated;
insert into auth.users(id,email,email_confirmed_at,aud,role)
select value,'hr-fixture-'||value::text||'@example.invalid',now(),'authenticated','authenticated' from hr_ids;
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from hr_ids where key='owner_a'),true);
insert into hr_ids values('org_a',public.bootstrap_organization('HR Fixture A','Main','UTC'));
insert into hr_ids select 'branch_a',id from public.branches where organization_id=(select value from hr_ids where key='org_a');
do $$begin
 begin perform public.save_employee((select value from hr_ids where key='org_a'),null,null,'EMP-01','Fixture Person','','employee',(select value from hr_ids where key='branch_a'),'2026-12-01','active',123456,'');raise exception 'FAIL: expired writes';exception when insufficient_privilege then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from hr_ids where key='owner_b'),true);
insert into hr_ids values('org_b',public.bootstrap_organization('HR Fixture B','Other','UTC'));
insert into hr_ids select 'branch_b',id from public.branches where organization_id=(select value from hr_ids where key='org_b');
reset role;
update public.subscriptions set state='active',expires_at=now()+interval '1 day',staff_limit=1 where organization_id in(select value from hr_ids where key in('org_a','org_b'));
insert into public.memberships(organization_id,user_id,role) values((select value from hr_ids where key='org_a'),(select value from hr_ids where key='manager'),'manager');
insert into public.branch_grants(organization_id,user_id,branch_id) values((select value from hr_ids where key='org_a'),(select value from hr_ids where key='manager'),(select value from hr_ids where key='branch_a'));
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from hr_ids where key='owner_a'),true);
insert into hr_ids values('employee',public.save_employee((select value from hr_ids where key='org_a'),null,null,'emp-01','Fixture Person','fixture@example.invalid','cashier',(select value from hr_ids where key='branch_a'),'2026-12-01','active',123456,''));
do $$declare org uuid:=(select value from hr_ids where key='org_a');branch uuid:=(select value from hr_ids where key='branch_a');emp uuid:=(select value from hr_ids where key='employee');version timestamptz;begin
 if not exists(select 1 from public.employees where id=emp and employee_code='EMP-01') then raise exception 'FAIL: code normalization';end if;
 if not exists(select 1 from public.employee_salaries where employee_id=emp and monthly_paisa=123456) then raise exception 'FAIL: salary persistence';end if;
 begin perform public.save_employee(org,null,null,'EMP-02','Limit Fixture','','employee',branch,'2026-12-01','active',null,'');raise exception 'FAIL: staff limit';exception when check_violation then null;end;
 begin perform public.save_employee(org,null,null,'EMP-03','Bad Branch','','employee',(select value from hr_ids where key='branch_b'),'2026-12-01','inactive',null,'');raise exception 'FAIL: foreign branch';exception when insufficient_privilege then null;end;
 begin perform public.save_employee(org,null,null,'EMP-04','Escalation','','owner',branch,'2026-12-01','inactive',null,'');raise exception 'FAIL: invalid role';exception when invalid_parameter_value then null;end;
 begin insert into public.employee_salaries(organization_id,employee_id,monthly_paisa) values(org,emp,1);raise exception 'FAIL: direct salary write';exception when insufficient_privilege then null;end;
 select updated_at into version from public.employees where id=emp;
 perform public.save_employee(org,emp,version,'EMP-01','Fixture Person','fixture@example.invalid','cashier',branch,'2026-12-01','inactive',123456,'Fixture deactivation');
 if not exists(select 1 from public.employees where id=emp and status='inactive') then raise exception 'FAIL: inactive record missing';end if;
 if not exists(select 1 from public.employee_salaries where employee_id=emp and monthly_paisa=123456) then raise exception 'FAIL: historical salary missing';end if;
 begin perform public.save_employee(org,emp,version,'EMP-01','Stale Update','','employee',branch,'2026-12-01','active',null,'Stale overwrite');raise exception 'FAIL: stale version accepted';exception when invalid_parameter_value then null;end;
 if not exists(select 1 from public.audit_events where record_id=emp and action='employee.inactive') then raise exception 'FAIL: deactivation audit';end if;
end$$;
insert into hr_ids values('second',public.save_employee((select value from hr_ids where key='org_a'),null,null,'EMP-02','Second Fixture','','employee',(select value from hr_ids where key='branch_a'),'2026-12-01','active',null,''));
do $$declare emp public.employees%rowtype;begin
 select * into emp from public.employees where id=(select value from hr_ids where key='employee');
 begin perform public.save_employee(emp.organization_id,emp.id,emp.updated_at,emp.employee_code,emp.name,emp.contact,emp.role,emp.branch_id,emp.join_date,'active',null,'Reactivate fixture');raise exception 'FAIL: reactivation limit';exception when check_violation then null;end;
 begin perform public.save_employee(emp.organization_id,null,null,'EMP-01','Duplicate','','employee',emp.branch_id,emp.join_date,'inactive',null,'');raise exception 'FAIL: code reused';exception when unique_violation then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from hr_ids where key='owner_b'),true);
do $$begin
 if exists(select 1 from public.employees) or exists(select 1 from public.employee_salaries) then raise exception 'FAIL: foreign HR visible';end if;
 begin perform public.save_employee((select value from hr_ids where key='org_a'),null,null,'BAD-01','Cross Tenant','','employee',(select value from hr_ids where key='branch_a'),'2026-12-01','inactive',null,'');raise exception 'FAIL: foreign HR mutation';exception when insufficient_privilege then null;end;
end$$;
select set_config('request.jwt.claim.sub',(select value::text from hr_ids where key='manager'),true);
do $$begin
 if exists(select 1 from public.employees) or exists(select 1 from public.employee_salaries) then raise exception 'FAIL: manager HR/salary exposure';end if;
 begin perform public.save_employee((select value from hr_ids where key='org_a'),null,null,'BAD-02','Manager Attack','','employee',(select value from hr_ids where key='branch_a'),'2026-12-01','inactive',null,'');raise exception 'FAIL: manager mutation';exception when insufficient_privilege then null;end;
end$$;
reset role;
update public.organizations set status='suspended' where id=(select value from hr_ids where key='org_a');
set local role authenticated;
select set_config('request.jwt.claim.sub',(select value::text from hr_ids where key='owner_a'),true);
do $$begin
 if (select count(*) from public.employees)<>2 then raise exception 'FAIL: retained suspended reads';end if;
 begin perform public.save_employee((select value from hr_ids where key='org_a'),null,null,'BAD-03','Suspended Write','','employee',(select value from hr_ids where key='branch_a'),'2026-12-01','inactive',null,'');raise exception 'FAIL: suspended write';exception when insufficient_privilege then null;end;
end$$;
reset role;
rollback;
select 'PASS: employee tenant isolation, owner-only salary, direct-write denial, limits, stale edits, deactivation history and suspension; fixtures rolled back' as result;
