-- Email-bound invitations; no bearer tokens or privileged Auth API required.
create table public.staff_invitations (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.organizations(id),
 email text not null check(email=lower(btrim(email)) and length(email)<=254),
 role text not null check(role in ('manager','cashier','employee')),
 branch_id uuid not null,
 created_by uuid not null references auth.users(id),
 created_at timestamptz not null default now(),
 expires_at timestamptz not null default now()+interval '7 days',
 accepted_by uuid references auth.users(id), accepted_at timestamptz, revoked_at timestamptz,
 foreign key(organization_id,branch_id) references public.branches(organization_id,id)
);
create index staff_invitations_email_idx on public.staff_invitations(email);
alter table public.staff_invitations enable row level security;
revoke all on public.staff_invitations from anon,authenticated;
grant select on public.staff_invitations to authenticated;
create policy invitation_owner_read on public.staff_invitations for select to authenticated using(public.is_owner(organization_id));

-- Serialize entitlement and staff-slot checks across creation and acceptance.
create function public.lock_staff_subscription(org uuid) returns integer
language plpgsql security definer set search_path='' as $$
declare org_status text; sub public.subscriptions%rowtype;
begin
 select status into org_status from public.organizations where id=org for update;
 select * into sub from public.subscriptions where organization_id=org for update;
 if org_status is distinct from 'active' or sub.organization_id is null or sub.state not in ('trial','active','grace') or sub.expires_at<=now() then
  raise exception 'An active subscription is required to change staff access.' using errcode='42501';
 end if;
 return sub.staff_limit;
end $$;
revoke all on function public.lock_staff_subscription(uuid) from public,anon,authenticated;

create function public.invite_staff(org uuid,invite_email text,staff_role text,branch uuid) returns uuid
language plpgsql security definer set search_path='' as $$
declare limit_count integer; result uuid; normalized text:=lower(btrim(invite_email));
begin
 if not public.is_owner(org) then raise exception 'Owner permission required.' using errcode='42501'; end if;
 limit_count:=public.lock_staff_subscription(org);
 if normalized is null or length(normalized)>254 or normalized !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'
  or staff_role is null or staff_role not in ('manager','cashier','employee') then
  raise exception 'Enter a valid email and staff role.' using errcode='22023';
 end if;
 if not exists(select 1 from public.branches where id=branch and organization_id=org and archived_at is null) then
  raise exception 'Choose an active branch in this organization.' using errcode='42501';
 end if;
 if exists(select 1 from public.memberships m join auth.users u on u.id=m.user_id where m.organization_id=org and lower(u.email)=normalized)
  or exists(select 1 from public.staff_invitations where organization_id=org and email=normalized and accepted_at is null and revoked_at is null and expires_at>now()) then
  raise exception 'This email already has membership or a pending invitation.' using errcode='23505';
 end if;
 if (select count(*) from public.audit_events where organization_id=org and action='staff.invited' and created_at>now()-interval '1 hour')>=30 then
  raise exception 'Invitation limit reached. Try again later.' using errcode='22023';
 end if;
 -- The owner is excluded from the plan's staff count; pending invitations reserve slots.
 if (select count(*) from public.memberships where organization_id=org and role<>'owner')+
  (select count(*) from public.staff_invitations where organization_id=org and accepted_at is null and revoked_at is null and expires_at>now())>=limit_count then
  raise exception 'Your plan staff limit has been reached.' using errcode='23514';
 end if;
 insert into public.staff_invitations(organization_id,email,role,branch_id,created_by) values(org,normalized,staff_role,branch,auth.uid()) returning id into result;
 insert into public.audit_events(organization_id,actor_id,action,record_id) values(org,auth.uid(),'staff.invited',result);
 return result;
end $$;

create function public.pending_staff_invitations() returns table(id uuid,organization_name text,role text,branch_name text,expires_at timestamptz)
language sql stable security definer set search_path='' as $$
 select i.id,o.name,i.role,b.name,i.expires_at from public.staff_invitations i
 join public.organizations o on o.id=i.organization_id
 join public.branches b on b.id=i.branch_id and b.organization_id=i.organization_id
 join auth.users u on u.id=auth.uid() and lower(u.email)=i.email and u.email_confirmed_at is not null
 where i.accepted_at is null and i.revoked_at is null and i.expires_at>now()
$$;

create function public.accept_staff_invitation(invitation uuid) returns uuid
language plpgsql security definer set search_path='' as $$
declare target public.staff_invitations%rowtype; org uuid; verified_email text; limit_count integer;
begin
 select lower(email) into verified_email from auth.users where id=auth.uid() and email_confirmed_at is not null;
 select organization_id into org from public.staff_invitations where id=invitation and email=verified_email;
 if org is null then raise exception 'Invitation unavailable for this verified email.' using errcode='42501'; end if;
 limit_count:=public.lock_staff_subscription(org);
 select * into target from public.staff_invitations where id=invitation for update;
 if target.accepted_by=auth.uid() and target.revoked_at is null and exists(select 1 from public.memberships where organization_id=org and user_id=auth.uid()) then return org; end if;
 if target.revoked_at is not null or target.accepted_at is not null or target.expires_at<=now() then
  raise exception 'Invitation expired or no longer available.' using errcode='42501';
 end if;
 if not exists(select 1 from public.branches where id=target.branch_id and organization_id=org and archived_at is null) then
  raise exception 'The assigned branch is no longer active.' using errcode='42501';
 end if;
 if exists(select 1 from public.memberships where organization_id=org and user_id=auth.uid()) then
  raise exception 'You already belong to this organization.' using errcode='23505';
 end if;
 if (select count(*) from public.memberships where organization_id=org and role<>'owner')>=limit_count then
  raise exception 'The organization staff limit has been reached.' using errcode='23514';
 end if;
 insert into public.memberships(organization_id,user_id,role) values(org,auth.uid(),target.role);
 insert into public.branch_grants(organization_id,user_id,branch_id) values(org,auth.uid(),target.branch_id);
 update public.staff_invitations set accepted_by=auth.uid(),accepted_at=now() where id=invitation;
 insert into public.audit_events(organization_id,actor_id,action,record_id) values(org,auth.uid(),'staff.accepted',invitation);
 return org;
end $$;

create function public.revoke_staff_invitation(invitation uuid) returns void
language plpgsql security definer set search_path='' as $$
declare org uuid;
begin
 select organization_id into org from public.staff_invitations where id=invitation;
 if org is null or not public.is_owner(org) then raise exception 'Owner permission required.' using errcode='42501'; end if;
 perform public.lock_staff_subscription(org);
 perform 1 from public.staff_invitations where id=invitation for update;
 if exists(select 1 from public.staff_invitations where id=invitation and accepted_at is not null) then
  raise exception 'Accepted invitations cannot be revoked. Membership is retained.' using errcode='22023';
 end if;
 update public.staff_invitations set revoked_at=now() where id=invitation and revoked_at is null;
 if found then insert into public.audit_events(organization_id,actor_id,action,record_id) values(org,auth.uid(),'staff.invitation_revoked',invitation); end if;
end $$;
revoke all on function public.invite_staff(uuid,text,text,uuid),public.pending_staff_invitations(),public.accept_staff_invitation(uuid),public.revoke_staff_invitation(uuid) from public,anon;
grant execute on function public.invite_staff(uuid,text,text,uuid),public.pending_staff_invitations(),public.accept_staff_invitation(uuid),public.revoke_staff_invitation(uuid) to authenticated;
