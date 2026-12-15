begin;
do $$declare row record;r jsonb;begin
 -- New and existing application tables must retain RLS, including private schemas.
 for row in select n.nspname,c.relname from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname in ('public','hr_private','attendance_private','inventory_private','pos_private','finance_private','platform_private','security_private','operations_private') and c.relkind in ('r','p') and not c.relrowsecurity loop
  raise exception 'FAIL RLS missing on %.%',row.nspname,row.relname;
 end loop;
 if has_function_privilege('anon','public.consume_request_limit(text,text)','execute') or has_function_privilege('authenticated','public.consume_request_limit(text,text)','execute') then raise exception 'FAIL limiter exposed to browser credentials';end if;
 if has_schema_privilege('authenticated','security_private','usage') or has_table_privilege('authenticated','security_private.request_limits','select,insert,update,delete') then raise exception 'FAIL limiter private data exposed';end if;
 for row in select p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','hr_private','attendance_private','inventory_private','pos_private','finance_private','platform_private','security_private','operations_private') and p.prosecdef and not (coalesce(p.proconfig,'{}') @> array['search_path=""'] or coalesce(p.proconfig,'{}') @> array['search_path=pg_catalog']) loop
  raise exception 'FAIL unsafe definer search_path: %',row.proname;
 end loop;
end$$;
set local role service_role;
do $$declare r jsonb;begin
 for i in 1..5 loop r:=public.consume_request_limit(repeat('a',64),'lead');if not(r->>'allowed')::boolean then raise exception 'FAIL premature throttle';end if;end loop;
 r:=public.consume_request_limit(repeat('a',64),'lead');if(r->>'allowed')::boolean or (r->>'retryAfter')::integer not between 1 and 900 then raise exception 'FAIL throttle bypass';end if;
 r:=public.consume_request_limit(repeat('b',64),'lead');if not(r->>'allowed')::boolean then raise exception 'FAIL cross-subject throttle';end if;
 r:=public.consume_request_limit(repeat('a',64),'api');if not(r->>'allowed')::boolean then raise exception 'FAIL scope collision';end if;
 begin perform public.consume_request_limit('raw-ip','lead');raise exception 'FAIL raw subject accepted';exception when invalid_parameter_value then null;end;
end$$;
reset role;
update security_private.request_limits set expires_at=now()-interval '1 second' where scope='lead' and subject_hash=repeat('a',64);
set local role service_role;
do $$begin if not(public.consume_request_limit(repeat('a',64),'lead')->>'allowed')::boolean then raise exception 'FAIL window did not reset';end if;end$$;
reset role;
set local role anon;
do $$begin begin perform public.consume_request_limit(repeat('a',64),'api');raise exception 'FAIL anonymous limiter execution';exception when insufficient_privilege then null;end;end$$;
reset role;
rollback;
select 'PASS security RLS, definer search paths, private limiter permissions, fixed quotas, subjects/scopes and expiry; fixtures rolled back' result;
