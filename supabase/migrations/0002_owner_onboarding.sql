-- Gate B: verified owner onboarding and subscription-gated branch management.
-- No client may choose an owner identity or grant themselves a paid entitlement.
alter table public.organizations add column status text not null default 'active'
  check (status in ('active','suspended'));
create index memberships_user_idx on public.memberships(user_id);
create index branch_grants_user_idx on public.branch_grants(user_id,organization_id);
create index branches_organization_idx on public.branches(organization_id);

create function public.is_member(org uuid) returns boolean
language sql stable security definer set search_path='' as $$
  select exists(select 1 from public.memberships m where m.organization_id=org and m.user_id=auth.uid())
$$;
create function public.has_branch_access(org uuid, branch uuid) returns boolean
language sql stable security definer set search_path='' as $$
  select public.is_owner(org) or exists (
    select 1 from public.branch_grants g join public.memberships m
      on m.organization_id=g.organization_id and m.user_id=g.user_id
    where g.organization_id=org and g.branch_id=branch and g.user_id=auth.uid()
  )
$$;
revoke all on function public.is_member(uuid),public.has_branch_access(uuid,uuid) from public,anon;
grant execute on function public.is_member(uuid),public.has_branch_access(uuid,uuid) to authenticated;
create policy member_organization_read on public.organizations for select to authenticated using(public.is_member(id));
create policy own_membership_read on public.memberships for select to authenticated using(user_id=auth.uid());
create policy own_branch_grant_read on public.branch_grants for select to authenticated using(user_id=auth.uid());
create policy assigned_branch_read on public.branches for select to authenticated using(public.has_branch_access(organization_id,id));
-- Products, costs, sales and audit records remain owner-only in this milestone.

create function public.bootstrap_organization(organization_name text,branch_name text,organization_timezone text default 'Asia/Karachi')
returns uuid language plpgsql security definer set search_path='' as $$
declare actor uuid := auth.uid(); org uuid; first_branch uuid;
begin
  if actor is null or not exists(select 1 from auth.users where id=actor and email_confirmed_at is not null) then
    raise exception 'Verify your email before creating an organization.' using errcode='42501';
  end if;
  if organization_name is null or length(btrim(organization_name)) not between 2 and 120
    or branch_name is null or length(btrim(branch_name)) not between 2 and 100
    or organization_timezone is null or not exists(select 1 from pg_catalog.pg_timezone_names where name=organization_timezone) then
    raise exception 'Enter a valid organization name, branch name and timezone.' using errcode='22023';
  end if;
  -- Serializes retries and concurrent bootstrap calls for this verified owner.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(actor::text,0));
  select organization_id into org from public.memberships where user_id=actor and role='owner' order by organization_id limit 1;
  if org is not null then return org; end if;
  insert into public.organizations(name,timezone) values(btrim(organization_name),organization_timezone) returning id into org;
  insert into public.memberships(organization_id,user_id,role) values(org,actor,'owner');
  insert into public.branches(organization_id,name) values(org,btrim(branch_name)) returning id into first_branch;
  -- Trial duration and payment terms are undecided in the PRD. Activation is manual.
  insert into public.subscriptions(organization_id,state,expires_at,branch_limit,staff_limit)
    values(org,'expired',now(),1,10);
  insert into public.audit_events(organization_id,actor_id,action,record_id,reason)
    values(org,actor,'organization.created',org,'Verified owner onboarding; awaiting pilot activation');
  return org;
end $$;
revoke all on function public.bootstrap_organization(text,text,text) from public,anon;
grant execute on function public.bootstrap_organization(text,text,text) to authenticated;

create function public.add_branch(org uuid,branch_name text) returns uuid
language plpgsql security definer set search_path='' as $$
declare organization_status text; subscription public.subscriptions%rowtype; result uuid;
begin
  if not public.is_owner(org) then raise exception 'Owner permission required.' using errcode='42501'; end if;
  if branch_name is null or length(btrim(branch_name)) not between 2 and 100 then raise exception 'Enter a branch name between 2 and 100 characters.' using errcode='22023'; end if;
  select status into organization_status from public.organizations where id=org for update;
  select * into subscription from public.subscriptions where organization_id=org for update;
  if (select count(*) from public.audit_events where organization_id=org and actor_id=auth.uid() and action in ('branch.created','branch.archived') and created_at>now()-interval '1 minute')>=20 then
    raise exception 'Too many branch changes. Please wait a minute.' using errcode='22023';
  end if;
  if organization_status <> 'active' or subscription.organization_id is null or subscription.state not in ('trial','active','grace') or subscription.expires_at<=now() then
    raise exception 'An active subscription is required to change branches.' using errcode='42501';
  end if;
  if (select count(*) from public.branches where organization_id=org and archived_at is null)>=subscription.branch_limit then
    raise exception 'Your plan branch limit has been reached.' using errcode='23514';
  end if;
  if exists(select 1 from public.branches where organization_id=org and archived_at is null and lower(name)=lower(btrim(branch_name))) then
    raise exception 'An active branch already uses this name.' using errcode='23505';
  end if;
  insert into public.branches(organization_id,name) values(org,btrim(branch_name)) returning id into result;
  insert into public.audit_events(organization_id,actor_id,action,record_id) values(org,auth.uid(),'branch.created',result);
  return result;
end $$;
create function public.archive_branch(org uuid,branch uuid,archive_reason text) returns void
language plpgsql security definer set search_path='' as $$
declare organization_status text; subscription public.subscriptions%rowtype;
begin
  if not public.is_owner(org) then raise exception 'Owner permission required.' using errcode='42501'; end if;
  if archive_reason is null or length(btrim(archive_reason)) not between 5 and 300 then raise exception 'Give an archive reason between 5 and 300 characters.' using errcode='22023'; end if;
  select status into organization_status from public.organizations where id=org for update;
  select * into subscription from public.subscriptions where organization_id=org for update;
  if (select count(*) from public.audit_events where organization_id=org and actor_id=auth.uid() and action in ('branch.created','branch.archived') and created_at>now()-interval '1 minute')>=20 then
    raise exception 'Too many branch changes. Please wait a minute.' using errcode='22023';
  end if;
  if organization_status <> 'active' or subscription.organization_id is null or subscription.state not in ('trial','active','grace') or subscription.expires_at<=now() then
    raise exception 'An active subscription is required to change branches.' using errcode='42501';
  end if;
  if not exists(select 1 from public.branches where id=branch and organization_id=org and archived_at is null) then
    raise exception 'Active branch not found.' using errcode='42501';
  end if;
  if (select count(*) from public.branches where organization_id=org and archived_at is null)<=1 then
    raise exception 'Keep at least one active branch.' using errcode='23514';
  end if;
  update public.branches set archived_at=now() where id=branch and organization_id=org;
  insert into public.audit_events(organization_id,actor_id,action,record_id,reason) values(org,auth.uid(),'branch.archived',branch,btrim(archive_reason));
end $$;
revoke all on function public.add_branch(uuid,text),public.archive_branch(uuid,uuid,text) from public,anon;
grant execute on function public.add_branch(uuid,text),public.archive_branch(uuid,uuid,text) to authenticated;
