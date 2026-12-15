begin;
-- Dashboard COGS/count lookups are correlated by invoice. Foreign keys do not
-- create these indexes automatically; preserve all financial/RLS semantics.
create index sale_lines_invoice_lookup on public.sale_lines(organization_id,sale_id);
create index sale_costs_invoice_lookup on inventory_private.sale_costs(organization_id,sale_id) include(total_cost_paisa,estimated);
commit;
