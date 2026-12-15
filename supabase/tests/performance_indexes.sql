begin;
do $$begin
 if not exists(select 1 from pg_indexes where schemaname='public' and indexname='sale_lines_invoice_lookup' and indexdef like '%(organization_id, sale_id)%') then raise exception 'FAIL invoice line lookup index';end if;
 if not exists(select 1 from pg_indexes where schemaname='inventory_private' and indexname='sale_costs_invoice_lookup' and indexdef like '%(organization_id, sale_id)%INCLUDE (total_cost_paisa, estimated)%') then raise exception 'FAIL private invoice cost lookup index';end if;
 if has_schema_privilege('authenticated','inventory_private','usage') or has_table_privilege('authenticated','inventory_private.sale_costs','select') then raise exception 'FAIL performance index leaked private costs';end if;
end$$;
rollback;
select 'PASS invoice lookup indexes exist without exposing private cost data' result;
