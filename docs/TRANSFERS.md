# INV-04 branch transfers

Open Transfers from the organization overview, stock ledger or Receiving. Select a source branch, choose a destination and add 1–25 distinct variants with whole quantities and a reason. Create a draft, open its details and dispatch its saved items. An assigned destination manager or owner then counts the delivery and confirms receipt.

## Workflow and permissions

- Draft: immutable item/branch labels and requested quantities, without reserving or moving stock. Source managers or owners can dispatch or cancel. Changes require cancelling and creating another draft.
- In transit: dispatch atomically deducts source on-hand stock, captures its exact carrying value and writes an immutable event. Goods are unavailable at both branches. A dispatched transfer cannot be cancelled or dispatched twice.
- Received: one full settlement accounts for every line as good received, damaged or missing. Only good units become destination on-hand stock. Damaged/missing counts and the required receipt/discrepancy reason are retained as a transit adjustment with a separate audit event. All-lost deliveries can settle without creating destination stock.
- Cancelled: a draft is closed without stock movement. Posted history cannot be edited or deleted.

Owners can operate both ends and view values. Managers need an existing branch grant at the source to create/dispatch/cancel, or at the destination to receive. A manager assigned to either end can read that transfer's retained route, items, quantities and actions; monetary fields are omitted. Routing exposes active destination IDs/names only, without granting destination stock, workforce or cost access. Cashiers, employees, other tenants and anonymous clients cannot use these workflows. Private intent/cost/settlement tables have RLS and no client schema/table/function access.

Each write locks the organization before authorization, then checks active organization/subscription and relevant branch status. Dispatch needs both branches active; receipt needs its destination active. A source archived after dispatch does not invalidate delivery to an active destination. Suspended/expired organizations retain history but cannot start new actions. Restore eligibility before settling a blocked transfer. Each draft is limited to 25 variants / 1,000,000 units per variant, with 30 new drafts per actor/organization/minute.

## Conservation and valuation

Dispatch uses the source's current moving weighted-average carrying value, rounded half-up to integer paisa. It retains this value and its estimated-cost flag before removing source stock, including full depletion. Later supplier receipts or catalog edits cannot reprice goods in transit.

Receipt adds the retained dispatched value to destination carrying value, independent of the destination's average or catalog reference cost. A discrepancy allocates `round(dispatched value × good units / dispatched units)` to good goods and the exact remainder to transit loss. Thus on-hand + transit quantities/values remain conserved for clean deliveries; with documented losses, on-hand + transit + written-off quantities/values remain conserved. Rounding never creates or loses a paisa. Destination valuation preserves estimated provenance if either existing or transferred goods carry estimates.

No stock adjustment is posted against destination on-hand for goods that never became available there. The immutable transfer receipt counts, loss value and `inventory.transfer_transit_adjustment` audit record document the transit write-off. Physical damaged goods are excluded from sellable stock; quarantine inventory, insurance claims, supplier returns and general-ledger accounting are outside this P0 workflow. The PRD's costing policy still needs accounting-adviser validation before a paid pilot.

## Retry recovery and history

Each create/action has an independent UUID intent. Exact retries (including reordered receipt lines) return the original result; changed content or another actor under the same reference is rejected. A unique action per transfer also blocks duplicate dispatch/receipt under different request IDs. Organization locking serializes transfers against sales, receipts and manual adjustments, preventing oversell and lost valuation updates.

The browser retains an uncertain request in session storage scoped to user/organization/source or transfer. A retry uses the original body and reference. Auth/network failures keep the pending intent; no new action is allowed until resolved. Keep the tab until resolution; cross-device recovery is not provided. Saved history remains available through branch/status/text filters and 20-row pagination, with links to retained item/action details. Transfer stock movements reference the action UUID; their source ID links to the transfer.

## Validation

- Production build/type checks and 27 unit tests passed.
- All eleven rollback-only SQL suites passed on disposable PostgreSQL. Transfer checks include state transitions, source/destination permission separation, manager field omission, private-cost isolation, one-time retries, insufficient/multi-item rollback, actual dispatched-cost freezing, half-up rounding, full estimated-stock depletion, all-lost receipt, discrepancies, immutable history, pagination, subscription expiry, archived destination and suspension.
- Real competing connections verified identical dispatch and receipt retries, distinct concurrent receipt IDs, clean cross-branch value conservation, and a sale denied after a competing dispatch. Existing stock, receipt and stale-snapshot races still pass.
- Connected Supabase migration/transfer preflight passed with all fixtures rolled back.
- Synthetic desktop and 360px UI checked for variant selection, receipt controls, manager cost omission and no page overflow. The temporary preview route was removed before release.
- Local access checks passed for anonymous API denial, foreign-origin mutation denial and protected workspace redirects. Production deployment/access verification is performed separately during release.

Real activated-account, two-branch browser acceptance and accounting-policy sign-off remain pilot checks. SMTP remains deferred. No production goods or user credentials are created by the regression fixtures.
