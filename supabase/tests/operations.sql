begin;
set local role anon;
do $$begin
 if not public.operations_probe() then raise exception 'FAIL readiness probe';end if;
 begin perform public.record_runtime_fault('route');raise exception 'FAIL browser fault injection';exception when insufficient_privilege then null;end;
 begin perform public.operations_status();raise exception 'FAIL anonymous status';exception when insufficient_privilege then null;end;
end$$;
reset role;
set local role authenticated;
do $$begin begin perform public.operations_status();raise exception 'FAIL nonfounder status';exception when insufficient_privilege then null;end;end$$;
reset role;
set local role service_role;
do $$begin
 for i in 1..4 loop perform public.record_runtime_fault('route');end loop;
 if not public.operations_probe() then raise exception 'FAIL threshold too low';end if;
 perform public.record_runtime_fault('render');
 if public.operations_probe() then raise exception 'FAIL error burst not detected';end if;
 begin perform public.record_runtime_fault('secret-user-path');raise exception 'FAIL arbitrary telemetry persisted';exception when invalid_parameter_value then null;end;
end$$;
reset role;
update operations_private.fault_minutes set minute=minute-interval '16 minutes';
do $$begin if not public.operations_probe() then raise exception 'FAIL recovery window';end if;end$$;
rollback;
select 'PASS operations readiness, private counters, denied telemetry injection, fault threshold and recovery window; fixtures rolled back' result;
