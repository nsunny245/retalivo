-- ATT-04: read-only scoped reports; one consistent statement snapshot, no pagination loss.
create function public.attendance_report_people(org uuid,branch uuid default null) returns jsonb
language plpgsql stable security definer set search_path='' as $$declare result jsonb;begin
 if not exists(select 1 from public.branches b where b.organization_id=org and (branch is null or b.id=branch) and public.can_manage_attendance(org,b.id)) or (branch is not null and not public.can_manage_attendance(org,branch)) then raise exception 'Branch attendance permission required.' using errcode='42501';end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',q.id,'code',q.code,'name',q.name) order by q.name,q.id),'[]'::jsonb) into result from (
 select distinct on(x.id) x.id,x.code,x.name from (
 select e.id,e.employee_code code,e.name,0 priority from public.employees e where e.organization_id=org and (branch is null or e.branch_id=branch) and public.can_manage_attendance(org,e.branch_id)
 union all select a.employee_id,a.employee_code,a.employee_name,1 from public.shift_assignments a where a.organization_id=org and (branch is null or a.branch_id=branch) and public.can_manage_attendance(org,a.branch_id)
 union all select s.employee_id,s.employee_code,s.employee_name,2 from attendance_private.effective_sessions(org,branch) s where public.can_manage_attendance(org,s.branch_id)
 )x order by x.id,x.priority,x.name
 )q;return result;
end$$;
create function public.attendance_report(org uuid,branch uuid,employee uuid,first_day date,last_day date) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare zone text;org_name text;as_of timestamptz:=statement_timestamp();result jsonb;n integer;begin
 if not exists(select 1 from public.branches b where b.organization_id=org and (branch is null or b.id=branch) and public.can_manage_attendance(org,b.id)) or (branch is not null and not public.can_manage_attendance(org,branch)) then raise exception 'Branch attendance permission required.' using errcode='42501';end if;
 if first_day is null or last_day is null or first_day<date '2000-01-01' or last_day>date '2100-12-31' or last_day<first_day or last_day-first_day>30 then raise exception 'Choose one day or a range of up to 31 days.' using errcode='22023';end if;
 if employee is not null and not exists(select 1 from jsonb_array_elements(public.attendance_report_people(org,branch)) p where (p->>'id')::uuid=employee) then raise exception 'Employee unavailable in this report scope.' using errcode='42501';end if;
 select timezone,name into zone,org_name from public.organizations where id=org;
 select count(*) into n from public.shift_assignments a cross join generate_series(0,last_day-first_day) d where a.organization_id=org and (branch is null or a.branch_id=branch) and public.can_manage_attendance(org,a.branch_id) and (employee is null or a.employee_id=employee) and a.cancelled_at is null and first_day+d>=a.effective_from and (a.effective_until is null or first_day+d<=a.effective_until);
 n:=n+(select count(*) from attendance_private.effective_sessions(org,branch) s where public.can_manage_attendance(org,s.branch_id) and (employee is null or s.employee_id=employee) and not s.voided and s.shift_snapshot is null and (s.check_in_at at time zone zone)::date between first_day and last_day);
 if n>10000 then raise exception 'Report exceeds 10,000 rows. Select a branch, employee or shorter period; no records have been truncated.' using errcode='22023';end if;
 with scheduled as materialized (
 select a.branch_id,b.name branch_name,attendance_private.shift_day(a,first_day+d,as_of) value
 from public.shift_assignments a join public.branches b on b.id=a.branch_id and b.organization_id=a.organization_id cross join generate_series(0,last_day-first_day) d
 where a.organization_id=org and (branch is null or a.branch_id=branch) and public.can_manage_attendance(org,a.branch_id) and (employee is null or a.employee_id=employee) and a.cancelled_at is null and first_day+d>=a.effective_from and (a.effective_until is null or first_day+d<=a.effective_until)
 ), rows as (
 select jsonb_build_object('key',value->>'assignmentId'||':'||(value->>'shiftDate'),'kind','scheduled','branchId',branch_id,'branchName',branch_name,'employeeId',value->>'employeeId','employeeCode',value->>'employeeCode','employeeName',value->>'employeeName','day',value->>'shiftDate','shiftName',value->>'shiftName','timezone',value->>'timezone','status',value->>'status','scheduledDay',value->>'status'<>'rest_day','scheduledMinutes',case when value->>'status'='timezone_review' then null else value->'scheduledMinutes' end,'recordedMinutes',case when value->>'status' in ('absent','rest_day') and (value->>'sessionCount')::integer=0 then '0'::jsonb else value->'recordedMinutes' end,'lateMinutes',value->'lateMinutes','overtimeMinutes',case when value->>'status' in ('absent','rest_day') and (value->>'sessionCount')::integer=0 then '0'::jsonb else value->'overtimeMinutes' end,'openSessions',value->'openSessions','sessionCount',value->'sessionCount','checkInAt',null,'checkOutAt',null) value from scheduled
 union all
 select jsonb_build_object('key',s.record_id,'kind','unscheduled','branchId',s.branch_id,'branchName',b.name,'employeeId',s.employee_id,'employeeCode',s.employee_code,'employeeName',s.employee_name,'day',(s.check_in_at at time zone zone)::date,'shiftName','Unscheduled','timezone',zone,'status',case when s.check_out_at is null or s.check_out_at>as_of then 'missing_checkout' else 'unscheduled' end,'scheduledDay',false,'scheduledMinutes',0,'recordedMinutes',case when s.check_out_at<=as_of then floor(extract(epoch from s.check_out_at-s.check_in_at)/60) else null end,'lateMinutes',0,'overtimeMinutes',null,'openSessions',case when s.check_out_at is null or s.check_out_at>as_of then 1 else 0 end,'sessionCount',1,'checkInAt',s.check_in_at,'checkOutAt',s.check_out_at)
 from attendance_private.effective_sessions(org,branch) s join public.branches b on b.id=s.branch_id and b.organization_id=s.organization_id
 where public.can_manage_attendance(org,s.branch_id) and (employee is null or s.employee_id=employee) and not s.voided and s.shift_snapshot is null and (s.check_in_at at time zone zone)::date between first_day and last_day
 ) select coalesce(jsonb_agg(value order by value->>'day',value->>'branchName',value->>'employeeName',value->>'key'),'[]'::jsonb) into result from rows;
 return jsonb_build_object('organization',org_name,'timezone',zone,'firstDay',first_day,'lastDay',last_day,'asOf',as_of,'rows',result);
end$$;
revoke all on function public.attendance_report_people(uuid,uuid),public.attendance_report(uuid,uuid,uuid,date,date) from public,anon;
grant execute on function public.attendance_report_people(uuid,uuid),public.attendance_report(uuid,uuid,uuid,date,date) to authenticated;
