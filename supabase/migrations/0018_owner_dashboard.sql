-- REP-01: read-only owner overview from retained transactional records.
begin;
create function inventory_private.dashboard_events(org uuid,branch uuid,first_day date,last_day date)
returns table(kind text,id uuid,branch_id uuid,day date,posted_at timestamptz,label text,source text,sales numeric,cogs numeric,expenses numeric,writeoff numeric,estimated boolean,missing_cost boolean)
language sql stable security definer set search_path='' as $$
 with scope as(select timezone,first_day::timestamp at time zone timezone lo,(last_day+1)::timestamp at time zone timezone hi from public.organizations where organizations.id=org)
 select 'sale',s.id,s.branch_id,(s.created_at at time zone z.timezone)::date,s.created_at,s.invoice_number,s.record_source,s.total_paisa::numeric,coalesce(c.cost,0),0::numeric,0::numeric,coalesce(c.estimated,false),c.n<>(select count(*) from public.sale_lines l where l.organization_id=org and l.sale_id=s.id)
 from public.sales s cross join scope z cross join lateral(select coalesce(sum(total_cost_paisa),0) cost,bool_or(sc.estimated) estimated,count(*) n from inventory_private.sale_costs sc where sc.organization_id=org and sc.sale_id=s.id)c where s.organization_id=org and(branch is null or s.branch_id=branch) and s.created_at>=z.lo and s.created_at<z.hi
 union all
 select 'return',r.id,r.branch_id,(r.posted_at at time zone z.timezone)::date,r.posted_at,s.invoice_number,'linked_return',-r.return_paisa,-coalesce(c.cost,0),0::numeric,coalesce(c.writeoff,0),coalesce(c.estimated,false),c.n<>(select count(*) from public.sale_return_lines l where l.organization_id=org and l.return_id=r.id)
 from public.sale_returns r join public.sales s on s.organization_id=r.organization_id and s.id=r.sale_id cross join scope z cross join lateral(select coalesce(sum(total_cost_paisa),0) cost,coalesce(sum(writeoff_cost_paisa),0) writeoff,bool_or(rc.estimated) estimated,count(*) n from inventory_private.return_costs rc where rc.organization_id=org and rc.return_id=r.id)c where r.organization_id=org and(branch is null or r.branch_id=branch) and r.posted_at>=z.lo and r.posted_at<z.hi
 union all
 select case when e.reverses is null then 'expense' else 'expense_reversal' end,e.id,e.branch_id,e.expense_date,e.posted_at,e.category,case when e.reverses is null then 'expense' else 'reversal' end,0::numeric,0::numeric,case when e.reverses is null then e.amount_paisa else -e.amount_paisa end,0::numeric,false,false
 from public.branch_expenses e where e.organization_id=org and(branch is null or e.branch_id=branch) and e.expense_date between first_day and last_day
$$;
create function inventory_private.dashboard_credit(org uuid,branch uuid)
returns table(id uuid,branch_id uuid,customer_id uuid,customer_name text,customer_reference text,invoice text,posted_at timestamptz,outstanding numeric,reconciled boolean)
language sql stable security definer set search_path='' as $$
 with invoices as materialized(select * from public.sales s where s.organization_id=org and s.method='credit' and s.record_source='checkout' and(branch is null or s.branch_id=branch)),
 initial as(select p.sale_id,sum(amount_paisa) amount from public.sale_payments p join invoices i on i.id=p.sale_id where p.organization_id=org group by p.sale_id),
 collections as(select p.sale_id,sum(amount_paisa) amount from public.credit_payments p join invoices i on i.id=p.sale_id where p.organization_id=org group by p.sale_id),
 returns as(select r.sale_id,sum(return_paisa) returned,sum(refund_paisa) refunded from public.sale_returns r join invoices i on i.id=r.sale_id where r.organization_id=org group by r.sale_id)
 select s.id,s.branch_id,c.id,c.name,c.reference,s.invoice_number,s.created_at,s.total_paisa-coalesce(r.returned,0)-coalesce(p.amount,0)-coalesce(a.amount,0)+coalesce(r.refunded,0),
 s.total_paisa-coalesce(r.returned,0)>=0 and coalesce(p.amount,0)+coalesce(a.amount,0)-coalesce(r.refunded,0)>=0 and s.total_paisa-coalesce(r.returned,0)-coalesce(p.amount,0)-coalesce(a.amount,0)+coalesce(r.refunded,0)>=0
 from invoices s join public.credit_customers c on c.organization_id=org and c.id=s.credit_customer_id left join initial p on p.sale_id=s.id left join collections a on a.sale_id=s.id left join returns r on r.sale_id=s.id
$$;
create function inventory_private.dashboard_guard(org uuid,branch uuid,first_day date,last_day date) returns void language plpgsql stable security definer set search_path='' as $$begin
 if not public.is_owner(org) or(branch is not null and not exists(select 1 from public.branches b where b.organization_id=org and b.id=branch)) then raise exception 'Organization owner access required.' using errcode='42501';end if;
 if first_day is null or last_day is null or first_day<date '2000-01-01' or last_day<first_day or last_day-first_day>365 or last_day>(select (statement_timestamp() at time zone timezone)::date from public.organizations where id=org) then raise exception 'Choose a valid period of up to 366 days, ending no later than today.' using errcode='22023';end if;
end$$;
create function public.owner_dashboard(org uuid,branch uuid,first_day date,last_day date,branch_page integer default 1) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare financial jsonb;branches jsonb;branch_total integer;stock jsonb;credit jsonb;attendance jsonb;chunk jsonb;cursor_day date;end_day date;n integer:=0;worked numeric:=0;scheduled integer:=0;late integer:=0;absent integer:=0;leave_days integer:=0;unresolved integer:=0;pending integer:=0;people integer;begin
 perform inventory_private.dashboard_guard(org,branch,first_day,last_day);
 if branch_page is null or branch_page not between 1 and 100000 then raise exception 'Check branch page.' using errcode='22023';end if;
 with events as materialized(select * from inventory_private.dashboard_events(org,branch,first_day,last_day))
 select jsonb_build_object('grossSalesPaisa',coalesce(sum(sales)filter(where kind='sale'),0)::text,'returnsPaisa',(-coalesce(sum(sales)filter(where kind='return'),0))::text,'netSalesPaisa',coalesce(sum(sales),0)::text,'netCogsPaisa',coalesce(sum(cogs),0)::text,'expensesPaisa',coalesce(sum(expenses),0)::text,'grossProfitPaisa',case when bool_or(missing_cost) then null else (coalesce(sum(sales),0)-coalesce(sum(cogs),0))::text end,'operatingEstimatePaisa',case when bool_or(missing_cost) then null else(coalesce(sum(sales),0)-coalesce(sum(cogs),0)-coalesce(sum(expenses),0))::text end,'returnWriteoffPaisa',coalesce(sum(writeoff),0)::text,'afterWriteoffsPaisa',case when bool_or(missing_cost) then null else(coalesce(sum(sales),0)-coalesce(sum(cogs),0)-coalesce(sum(expenses),0)-coalesce(sum(writeoff),0))::text end,'saleCount',count(*)filter(where kind='sale'),'returnCount',count(*)filter(where kind='return'),'expenseCount',count(*)filter(where kind in ('expense','expense_reversal')),'estimatedCostEvents',count(*)filter(where estimated),'missingCostEvents',count(*)filter(where missing_cost),'legacyInvoices',count(*)filter(where source='legacy')) into financial from events;
 with c as materialized(select * from inventory_private.dashboard_credit(org,branch))
 select jsonb_build_object('outstandingPaisa',coalesce(sum(outstanding),0)::text,'openInvoices',count(*)filter(where outstanding>0),'unreconciledInvoices',count(*)filter(where not reconciled)) into credit from c;
 select count(*) into branch_total from public.branches b where b.organization_id=org and(branch is null or b.id=branch);
 with b as materialized(select * from public.branches b where b.organization_id=org and(branch is null or b.id=branch) order by b.name,b.id limit 20 offset(branch_page-1)*20),
 e as materialized(select * from inventory_private.dashboard_events(org,branch,first_day,last_day)),c as materialized(select * from inventory_private.dashboard_credit(org,branch))
 select coalesce(jsonb_agg(jsonb_build_object('id',b.id,'name',b.name,'archived',b.archived_at is not null,'netSalesPaisa',f.sales::text,'expensesPaisa',f.expenses::text,'grossProfitPaisa',case when f.missing then null else(f.sales-f.cogs)::text end,'operatingEstimatePaisa',case when f.missing then null else(f.sales-f.cogs-f.expenses)::text end,'outstandingPaisa',a.outstanding::text) order by b.name,b.id),'[]') into branches
 from b cross join lateral(select coalesce(sum(sales),0) sales,coalesce(sum(cogs),0) cogs,coalesce(sum(expenses),0) expenses,coalesce(bool_or(missing_cost),false) missing from e where e.branch_id=b.id)f cross join lateral(select coalesce(sum(outstanding),0) outstanding from c where c.branch_id=b.id)a;
 stock:=public.inventory_position(org,branch,'',true,1,false);
 -- Reuse effective attendance and its shift/leave/correction rules, with a bounded summary.
 begin
 cursor_day:=first_day;
 while cursor_day<=last_day loop
 end_day:=least(cursor_day+30,last_day);chunk:=public.attendance_report(org,branch,null,cursor_day,end_day);
 n:=n+jsonb_array_length(chunk->'rows');if n>10000 then raise exception 'Attendance summary exceeds 10,000 employee-days. Choose a branch or shorter period.' using errcode='22023';end if;
 select worked+coalesce(sum((r->>'recordedMinutes')::numeric),0),scheduled+count(*)filter(where(r->>'scheduledDay')::boolean),late+count(*)filter(where(r->>'lateMinutes')::numeric>0),absent+count(*)filter(where r->>'status'='absent'),leave_days+count(*)filter(where r->>'status'='approved_leave'),unresolved+count(*)filter(where r->>'status' in ('missing_checkout','checked_in','timezone_review','unmatched','leave_conflict')),pending+count(*)filter(where r->>'status' in ('pending','upcoming')) into worked,scheduled,late,absent,leave_days,unresolved,pending from jsonb_array_elements(chunk->'rows')r;
 cursor_day:=end_day+1;
 end loop;
 select count(*) into people from public.employees e where e.organization_id=org and(branch is null or e.branch_id=branch) and e.status='active';
 attendance:=jsonb_build_object('available',true,'recordedMinutes',worked::text,'scheduledDays',scheduled,'lateDays',late,'absences',absent,'leaveDays',leave_days,'unresolved',unresolved,'pending',pending,'rows',n,'activeEmployees',people);
 exception when invalid_parameter_value then attendance:=jsonb_build_object('available',false,'message','Attendance summary exceeds its safe report size. Choose a branch or shorter period; financial totals are complete.');end;
 return jsonb_build_object('asOf',statement_timestamp(),'firstDay',first_day,'lastDay',last_day,'timezone',(select timezone from public.organizations where id=org),'financial',financial,'credit',credit,'branches',branches,'branchTotal',branch_total,'lowStock',stock,'attendance',attendance);
end$$;
create function public.owner_dashboard_records(org uuid,branch uuid,first_day date,last_day date,record_kind text,page_number integer default 1) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare rows jsonb;n integer;total numeric;begin
 perform inventory_private.dashboard_guard(org,branch,first_day,last_day);
 if record_kind is null or record_kind not in ('net_sales','sales','returns','expenses','credit') or page_number is null or page_number not between 1 and 100000 then raise exception 'Check dashboard record filters.' using errcode='22023';end if;
 if record_kind='credit' then
 with matched as materialized(select * from inventory_private.dashboard_credit(org,branch) where outstanding<>0 or not reconciled),paged as(select * from matched order by posted_at,id limit 20 offset(page_number-1)*20)
 select(select count(*) from matched),(select coalesce(sum(outstanding),0) from matched),coalesce(jsonb_agg(jsonb_build_object('id',p.id,'branchId',p.branch_id,'branch',b.name,'day',(p.posted_at at time zone o.timezone)::date,'postedAt',p.posted_at,'label',p.invoice,'source','credit','amountPaisa',p.outstanding::text,'customerId',p.customer_id,'customer',p.customer_name,'reconciled',p.reconciled) order by p.posted_at,p.id),'[]') into n,total,rows from paged p join public.branches b on b.organization_id=org and b.id=p.branch_id join public.organizations o on o.id=org;
 else
 with matched as materialized(select * from inventory_private.dashboard_events(org,branch,first_day,last_day) where(record_kind='net_sales' and kind in ('sale','return'))or(record_kind='sales' and kind='sale')or(record_kind='returns' and kind='return')or(record_kind='expenses' and kind in ('expense','expense_reversal'))),paged as(select * from matched order by day desc,posted_at desc,id desc limit 20 offset(page_number-1)*20)
 select(select count(*) from matched),(select coalesce(sum(case when record_kind='expenses' then expenses else sales end),0) from matched),coalesce(jsonb_agg(jsonb_build_object('id',p.id,'branchId',p.branch_id,'branch',b.name,'day',p.day,'postedAt',p.posted_at,'label',p.label,'source',p.source,'amountPaisa',case when record_kind='expenses' then p.expenses else p.sales end::text,'cogsPaisa',case when p.missing_cost then null else p.cogs::text end,'estimated',p.estimated,'invoiceId',case when p.kind='return' then(select sale_id from public.sale_returns where organization_id=org and sale_returns.id=p.id)else p.id end) order by p.day desc,p.posted_at desc,p.id desc),'[]') into n,total,rows from paged p join public.branches b on b.organization_id=org and b.id=p.branch_id;
 end if;
 return jsonb_build_object('rows',rows,'total',n,'amountPaisa',total::text,'kind',record_kind,'asOf',statement_timestamp());
end$$;
revoke all on function inventory_private.dashboard_events(uuid,uuid,date,date),inventory_private.dashboard_credit(uuid,uuid),inventory_private.dashboard_guard(uuid,uuid,date,date) from public,anon,authenticated;
revoke all on function public.owner_dashboard(uuid,uuid,date,date,integer),public.owner_dashboard_records(uuid,uuid,date,date,text,integer) from public,anon;
grant execute on function public.owner_dashboard(uuid,uuid,date,date,integer),public.owner_dashboard_records(uuid,uuid,date,date,text,integer) to authenticated;
commit;
