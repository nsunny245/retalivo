-- FIN-01: immutable expenses/reversals and branch-day cash count snapshots.
begin;
create table public.branch_expenses(
 id uuid primary key,organization_id uuid not null,branch_id uuid not null,
 category text not null check(category in ('rent','utilities','supplies','transport','maintenance','staff','other')),
 expense_date date not null,amount_paisa bigint not null check(amount_paisa between 1 and 999999999999),
 method text not null check(method in ('cash','card','bank_transfer')),reference text not null check(length(reference)<=80),
 reason text not null check(length(btrim(reason)) between 5 and 300),actor_id uuid not null references auth.users(id),posted_at timestamptz not null default clock_timestamp(),
 reverses uuid,unique(organization_id,branch_id,id),unique(reverses),
 foreign key(organization_id,branch_id) references public.branches(organization_id,id),
 foreign key(organization_id,branch_id,reverses) references public.branch_expenses(organization_id,branch_id,id)
);
create index expenses_branch_day on public.branch_expenses(organization_id,branch_id,expense_date,posted_at,id);
create table public.cash_counts(
 id uuid primary key,organization_id uuid not null,branch_id uuid not null,cash_date date not null,
 opening_paisa bigint not null check(opening_paisa between 0 and 999999999999),counted_paisa bigint not null check(counted_paisa between 0 and 999999999999),
 activity_paisa numeric(30,0) not null,expected_paisa numeric(30,0) not null,difference_paisa numeric(30,0) not null,revision text not null,activity_revision text not null,
 reason text not null check(length(btrim(reason)) between 5 and 300),actor_id uuid not null references auth.users(id),posted_at timestamptz not null default clock_timestamp(),
 check(expected_paisa=opening_paisa+activity_paisa),check(difference_paisa=counted_paisa-expected_paisa),
 foreign key(organization_id,branch_id) references public.branches(organization_id,id)
);
create index cash_counts_branch_day on public.cash_counts(organization_id,branch_id,cash_date,posted_at,id);
create table inventory_private.finance_intents(id uuid primary key,actor_id uuid not null,payload jsonb not null);
alter table public.branch_expenses enable row level security;alter table public.cash_counts enable row level security;alter table inventory_private.finance_intents enable row level security;
revoke all on public.branch_expenses,public.cash_counts from public,anon,authenticated;
grant select on public.branch_expenses,public.cash_counts to authenticated;
create policy expense_read on public.branch_expenses for select to authenticated using(public.can_manage_attendance(organization_id,branch_id));
create policy cash_count_read on public.cash_counts for select to authenticated using(public.can_checkout(organization_id,branch_id));
create trigger expense_immutable before update or delete on public.branch_expenses for each row execute function inventory_private.immutable();
create trigger cash_count_immutable before update or delete on public.cash_counts for each row execute function inventory_private.immutable();
create trigger finance_intent_immutable before update or delete on inventory_private.finance_intents for each row execute function inventory_private.immutable();
-- Cash follows the organization-local posting day, independently of an expense's business date.
-- Invoice tender includes change: the retained net payment amount is the actual drawer increase.
create function inventory_private.cash_activity(org uuid,branch uuid,day date) returns jsonb language sql stable security definer set search_path='' as $$
 with bounds as(select day::timestamp at time zone o.timezone lo,(day+1)::timestamp at time zone o.timezone hi from public.organizations o where o.id=org),
 events as(
 select 'sale' kind,p.id,p.amount_paisa::numeric amount,p.recorded_at stamp from public.sale_payments p join public.sales s on s.organization_id=p.organization_id and s.id=p.sale_id cross join bounds b where s.organization_id=org and s.branch_id=branch and s.record_source='checkout' and p.method='cash' and p.recorded_at>=b.lo and p.recorded_at<b.hi
 union all select 'collection',p.id,p.amount_paisa,p.posted_at from public.credit_payments p join public.sales s on s.organization_id=p.organization_id and s.id=p.sale_id cross join bounds b where s.organization_id=org and s.branch_id=branch and p.method='cash' and p.posted_at>=b.lo and p.posted_at<b.hi
 union all select 'refund',r.id,-r.refund_paisa,r.posted_at from public.sale_returns r cross join bounds b where r.organization_id=org and r.branch_id=branch and r.refund_method='cash' and r.refund_paisa>0 and r.posted_at>=b.lo and r.posted_at<b.hi
 union all select case when e.reverses is null then 'expense' else 'reversal' end,e.id,case when e.reverses is null then -e.amount_paisa else e.amount_paisa end,e.posted_at from public.branch_expenses e cross join bounds b where e.organization_id=org and e.branch_id=branch and e.method='cash' and e.posted_at>=b.lo and e.posted_at<b.hi
 )
 select jsonb_build_object('salesPaisa',coalesce(sum(amount) filter(where kind='sale'),0)::text,'collectionsPaisa',coalesce(sum(amount) filter(where kind='collection'),0)::text,'refundsPaisa',(-coalesce(sum(amount) filter(where kind='refund'),0))::text,'expensesPaisa',(-coalesce(sum(amount) filter(where kind='expense'),0))::text,'reversalsPaisa',coalesce(sum(amount) filter(where kind='reversal'),0)::text,'activityPaisa',coalesce(sum(amount),0)::text,'eventCount',count(*),'revision',md5(coalesce(string_agg(kind||id::text||amount::text||extract(epoch from stamp)::text,'|' order by kind,id),''))) from events
$$;
create function public.post_branch_expense(org uuid,branch uuid,request_id uuid,category text,business_date date,amount bigint,payment_method text,reference text,post_reason text,reversal_of uuid default null) returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare intent_payload jsonb;e public.branch_expenses%rowtype;today date;begin
 perform 1 from public.organizations where id=org for update;
 if not public.can_manage_attendance(org,branch) then raise exception 'Assigned manager or owner required.' using errcode='42501';end if;
 if request_id is null or category is null or category not in ('rent','utilities','supplies','transport','maintenance','staff','other') or business_date is null or amount is null or amount not between 1 and 999999999999 or payment_method is null or payment_method not in ('cash','card','bank_transfer') or reference is null or length(btrim(reference))>80 or post_reason is null or length(btrim(post_reason)) not between 5 and 300 then raise exception 'Check expense category, date, amount, method and reason.' using errcode='22023';end if;
 intent_payload:=jsonb_build_object('operation','expense','org',org,'branch',branch,'category',category,'date',business_date,'amount',amount,'method',payment_method,'reference',btrim(reference),'reason',btrim(post_reason),'reverses',reversal_of);
 if exists(select 1 from inventory_private.finance_intents where id=request_id) then
 if exists(select 1 from inventory_private.finance_intents where id=request_id and actor_id=auth.uid() and finance_intents.payload=intent_payload) then return jsonb_build_object('id',request_id,'replayed',true);end if;
 raise exception 'Request reference already used with different details.' using errcode='23514';end if;
 perform public.lock_staff_subscription(org);
 if not public.checkout_writable(org,branch) then raise exception 'Active branch required.' using errcode='42501';end if;
 update public.organizations set inventory_revision=inventory_revision+1 where id=org;
 select (clock_timestamp() at time zone timezone)::date into today from public.organizations where id=org;
 if business_date<date '2000-01-01' or business_date>today then raise exception 'Expense date must be between 2000 and today in the organization timezone.' using errcode='22023';end if;
 if(select count(*) from public.branch_expenses where organization_id=org and actor_id=auth.uid() and posted_at>clock_timestamp()-interval '1 minute')>=60 then raise exception 'Too many expense entries. Wait a minute.' using errcode='22023';end if;
 if reversal_of is not null then
 select * into e from public.branch_expenses where organization_id=org and branch_id=branch and id=reversal_of;
 if e.id is null or e.reverses is not null or exists(select 1 from public.branch_expenses where reverses=reversal_of) then raise exception 'Original expense unavailable or already reversed.' using errcode='23514';end if;
 if category<>e.category or business_date<>e.expense_date or amount<>e.amount_paisa or payment_method<>e.method or btrim(reference)<>e.reference then raise exception 'A reversal must exactly offset its original expense.' using errcode='23514';end if;
 end if;
 insert into public.branch_expenses values(request_id,org,branch,category,business_date,amount,payment_method,btrim(reference),btrim(post_reason),auth.uid(),clock_timestamp(),reversal_of);
 insert into inventory_private.finance_intents values(request_id,auth.uid(),intent_payload);
 insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(org,auth.uid(),case when reversal_of is null then 'finance.expense_posted' else 'finance.expense_reversed' end,request_id,btrim(post_reason));
 return jsonb_build_object('id',request_id,'replayed',false);
end$$;
create function public.record_cash_count(org uuid,branch uuid,request_id uuid,day date,opening bigint,counted bigint,expected_revision text,post_reason text) returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare intent_payload jsonb;a jsonb;today date;begin
 perform 1 from public.organizations where id=org for update;
 if not public.can_checkout(org,branch) then raise exception 'Assigned cashier, manager or owner required.' using errcode='42501';end if;
 if request_id is null or day is null or opening is null or opening not between 0 and 999999999999 or counted is null or counted not between 0 and 999999999999 or expected_revision is null or expected_revision!~'^[a-f0-9]{32}$' or post_reason is null or length(btrim(post_reason)) not between 5 and 300 then raise exception 'Check cash count, opening float and reason.' using errcode='22023';end if;
 intent_payload:=jsonb_build_object('operation','count','org',org,'branch',branch,'day',day,'opening',opening,'counted',counted,'revision',expected_revision,'reason',btrim(post_reason));
 if exists(select 1 from inventory_private.finance_intents where id=request_id) then
 if exists(select 1 from inventory_private.finance_intents where id=request_id and actor_id=auth.uid() and finance_intents.payload=intent_payload) then return jsonb_build_object('id',request_id,'replayed',true);end if;
 raise exception 'Request reference already used with different details.' using errcode='23514';end if;
 perform public.lock_staff_subscription(org);
 if not public.checkout_writable(org,branch) then raise exception 'Active branch required.' using errcode='42501';end if;
 update public.organizations set inventory_revision=inventory_revision+1 where id=org;
 select (clock_timestamp() at time zone timezone)::date into today from public.organizations where id=org;
 if day<date '2000-01-01' or day>today then raise exception 'Cash date must be between 2000 and today.' using errcode='22023';end if;
 if(select count(*) from public.cash_counts where organization_id=org and actor_id=auth.uid() and posted_at>clock_timestamp()-interval '1 minute')>=30 then raise exception 'Too many counts. Wait a minute.' using errcode='22023';end if;
 a:=inventory_private.cash_activity(org,branch,day);
 -- Include the latest count in the revision to prevent overwriting another cashier's review.
 if md5((a->>'revision')||coalesce((select id::text from public.cash_counts where organization_id=org and branch_id=branch and cash_date=day order by posted_at desc,id desc limit 1),''))<>expected_revision then raise exception 'Cash activity or latest count changed. Refresh and recount before saving.' using errcode='23514';end if;
 insert into public.cash_counts values(request_id,org,branch,day,opening,counted,(a->>'activityPaisa')::numeric,opening+(a->>'activityPaisa')::numeric,counted-opening-(a->>'activityPaisa')::numeric,expected_revision,a->>'revision',btrim(post_reason),auth.uid(),clock_timestamp());
 insert into inventory_private.finance_intents values(request_id,auth.uid(),intent_payload);
 insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(org,auth.uid(),'finance.cash_counted',request_id,btrim(post_reason));
 return jsonb_build_object('id',request_id,'replayed',false);
end$$;
create function public.branch_finance(org uuid,branch uuid,day date,category_filter text default '',page_number integer default 1,count_page integer default 1) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare a jsonb;expenses jsonb:='[]';counts jsonb;latest public.cash_counts%rowtype;total integer:=0;count_total integer;net numeric:=0;legacy integer;manage boolean;begin
 if not public.can_checkout(org,branch) then raise exception 'Branch finance access required.' using errcode='42501';end if;
 if day is null or day<date '2000-01-01' or day>(select (clock_timestamp() at time zone timezone)::date from public.organizations where id=org) or category_filter is null or category_filter not in ('','rent','utilities','supplies','transport','maintenance','staff','other') or page_number is null or page_number not between 1 and 100000 or count_page is null or count_page not between 1 and 100000 then raise exception 'Check finance date, category and pages.' using errcode='22023';end if;
 manage:=public.can_manage_attendance(org,branch);a:=inventory_private.cash_activity(org,branch,day);
 select * into latest from public.cash_counts where organization_id=org and branch_id=branch and cash_date=day order by posted_at desc,id desc limit 1;
 if manage then
 select count(*),coalesce(sum(case when reverses is null then amount_paisa else -amount_paisa end),0) into total,net from public.branch_expenses where organization_id=org and branch_id=branch and expense_date=day and(category_filter='' or category=category_filter);
 select coalesce(jsonb_agg(jsonb_build_object('id',e.id,'category',e.category,'date',e.expense_date,'amountPaisa',e.amount_paisa::text,'method',e.method,'reference',e.reference,'reason',e.reason,'actorId',e.actor_id,'postedAt',e.posted_at,'reverses',e.reverses,'reversedBy',(select id from public.branch_expenses where reverses=e.id)) order by e.posted_at desc,e.id desc),'[]') into expenses from(select * from public.branch_expenses where organization_id=org and branch_id=branch and expense_date=day and(category_filter='' or category=category_filter) order by posted_at desc,id desc limit 20 offset(page_number-1)*20)e;
 end if;
 select count(*) into count_total from public.cash_counts where organization_id=org and branch_id=branch and cash_date=day;
 select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'openingPaisa',c.opening_paisa::text,'countedPaisa',c.counted_paisa::text,'activityPaisa',c.activity_paisa::text,'expectedPaisa',c.expected_paisa::text,'differencePaisa',c.difference_paisa::text,'reason',c.reason,'actorId',c.actor_id,'postedAt',c.posted_at) order by c.posted_at desc,c.id desc),'[]') into counts from(select * from public.cash_counts where organization_id=org and branch_id=branch and cash_date=day order by posted_at desc,id desc limit 20 offset(count_page-1)*20)c;
 select count(*) into legacy from public.sales s join public.organizations o on o.id=s.organization_id where s.organization_id=org and s.branch_id=branch and s.record_source='legacy' and(s.created_at at time zone o.timezone)::date=day;
 return jsonb_build_object('cash',a||jsonb_build_object('revision',md5((a->>'revision')||coalesce(latest.id::text,''))),'expenses',expenses,'expenseTotal',total,'netExpensesPaisa',net::text,'counts',counts,'countTotal',count_total,'latestCountId',latest.id,'countStale',latest.id is not null and latest.activity_revision<>(a->>'revision'),'legacyInvoicesExcluded',legacy,'canManage',manage);
end$$;
revoke all on function inventory_private.cash_activity(uuid,uuid,date) from public,anon,authenticated;
revoke all on inventory_private.finance_intents from public,anon,authenticated;
revoke all on function public.post_branch_expense(uuid,uuid,uuid,text,date,bigint,text,text,text,uuid),public.record_cash_count(uuid,uuid,uuid,date,bigint,bigint,text,text),public.branch_finance(uuid,uuid,date,text,integer,integer) from public,anon;
grant execute on function public.post_branch_expense(uuid,uuid,uuid,text,date,bigint,text,text,text,uuid),public.record_cash_count(uuid,uuid,uuid,date,bigint,bigint,text,text),public.branch_finance(uuid,uuid,date,text,integer,integer) to authenticated;
commit;
