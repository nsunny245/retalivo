begin;
create schema if not exists security_private;
revoke all on schema security_private from public,anon,authenticated;
create table security_private.request_limits (
 scope text not null check(scope in ('api','lead','kiosk')),
 subject_hash text not null check(subject_hash ~ '^[a-f0-9]{64}$'),
 expires_at timestamptz not null,
 attempts integer not null check(attempts>0),
 primary key(scope,subject_hash)
);
alter table security_private.request_limits enable row level security;
create index request_limits_expiry on security_private.request_limits(expires_at);
revoke all on security_private.request_limits from public,anon,authenticated;
-- Only server credentials may call this fixed-policy limiter. Caller cannot choose limits.
create function public.consume_request_limit(subject_hash text,scope text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare max_requests integer;window_seconds integer;used integer;deadline timestamptz;stamp timestamptz:=clock_timestamp();
begin
 if subject_hash is null or subject_hash !~ '^[a-f0-9]{64}$' then raise exception 'Invalid limiter subject.' using errcode='22023';end if;
 case scope when 'api' then max_requests:=240;window_seconds:=60;
 when 'kiosk' then max_requests:=120;window_seconds:=60;
 when 'lead' then max_requests:=5;window_seconds:=900;
 else raise exception 'Invalid limiter scope.' using errcode='22023';end case;
 -- Bounded cleanup; no raw IP, email, body, credential or employee information is stored.
 delete from security_private.request_limits where ctid in(select r.ctid from security_private.request_limits r where r.expires_at<stamp-interval '1 day' order by r.expires_at limit 100);
 insert into security_private.request_limits as r(scope,subject_hash,expires_at,attempts)
 values(scope,subject_hash,stamp+make_interval(secs=>window_seconds),1)
 on conflict on constraint request_limits_pkey do update set
 attempts=case when r.expires_at<=stamp then 1 else least(r.attempts+1,max_requests+1) end,
 expires_at=case when r.expires_at<=stamp then stamp+make_interval(secs=>window_seconds) else r.expires_at end
 returning r.attempts,r.expires_at into used,deadline;
 return jsonb_build_object('allowed',used<=max_requests,'retryAfter',greatest(1,ceil(extract(epoch from deadline-stamp)))::integer);
end$$;
revoke all on function public.consume_request_limit(text,text) from public,anon,authenticated;
grant execute on function public.consume_request_limit(text,text) to service_role;
-- Secure future application-owned objects by default; later migrations must grant deliberately.
alter default privileges for role postgres in schema public revoke execute on functions from public;
commit;
