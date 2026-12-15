begin;
create schema operations_private;
revoke all on schema operations_private from public,anon,authenticated;
create table operations_private.fault_minutes(minute timestamptz not null,source text not null check(source in ('render','route','proxy','database','unknown')),faults integer not null check(faults>0),primary key(minute,source));
alter table operations_private.fault_minutes enable row level security;
revoke all on operations_private.fault_minutes from public,anon,authenticated;
create function public.record_runtime_fault(source_scope text) returns void language plpgsql security definer set search_path='' as $$
declare stamp timestamptz:=date_trunc('minute',clock_timestamp());begin
 if source_scope is null or source_scope not in ('render','route','proxy','database','unknown') then raise exception 'Invalid fault scope.' using errcode='22023';end if;
 delete from operations_private.fault_minutes where minute<stamp-interval '25 hours';
 insert into operations_private.fault_minutes as f values(stamp,source_scope,1) on conflict(minute,source) do update set faults=least(f.faults+1,1000000);
end$$;
revoke all on function public.record_runtime_fault(text) from public,anon,authenticated;
grant execute on function public.record_runtime_fault(text) to service_role;
create function public.operations_probe() returns boolean language sql stable security definer set search_path='' as $$
 select to_regclass('security_private.request_limits') is not null
 and to_regprocedure('public.platform_access()') is not null
 and to_regprocedure('public.finalize_checkout(uuid,uuid,uuid,jsonb,bigint,text,text,bigint,text,text,text)') is not null
 and not exists(select 1 from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace where n.nspname in ('public','attendance_private','inventory_private','platform_private','security_private','operations_private') and c.relkind in ('r','p') and not c.relrowsecurity)
 and (select coalesce(sum(faults),0)<5 from operations_private.fault_minutes where minute>=statement_timestamp()-interval '15 minutes');
$$;
revoke all on function public.operations_probe() from public;
grant execute on function public.operations_probe() to anon,authenticated,service_role;
create function public.operations_status() returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 perform platform_private.require_admin();
 return jsonb_build_object('ready',public.operations_probe(),'asOf',statement_timestamp(),'faults15m',(select coalesce(sum(faults),0) from operations_private.fault_minutes where minute>=statement_timestamp()-interval '15 minutes'),'faults24h',(select coalesce(sum(faults),0) from operations_private.fault_minutes where minute>=statement_timestamp()-interval '24 hours'),'sources',(select coalesce(jsonb_agg(r),'[]') from(select source,sum(faults) faults from operations_private.fault_minutes where minute>=statement_timestamp()-interval '24 hours' group by source) r));
end$$;
revoke all on function public.operations_status() from public,anon;
grant execute on function public.operations_status() to authenticated;
commit;
