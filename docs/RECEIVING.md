# INV-03 receiving

Open Receiving from the organization or stock ledger. Choose a branch, search the paginated variant picker, add up to 25 distinct active variants, then enter whole received quantities, actual supplier unit costs, supplier name, optional supplier invoice/delivery reference and posting reason. Review the exact PKR receipt total and confirm posting. A saved receipt links to its immutable item details and matching stock document.

Owners post deliveries and view costs/valuation. Assigned managers can read branch receipts and quantities, with all cost/value fields omitted. Cashiers/employees cannot read receiving records. Catalog unit costs remain separate reference prices; supplier costs never silently overwrite them. Archived branches, expired subscriptions and suspended organizations retain readable history but block new receipts.

A UUID identifies the complete receipt intent. Exact retries, including reordered lines, return the same receipt. Changed details under that UUID are rejected. A nonblank supplier reference is unique per organization and normalized supplier name, ignoring case/edge spaces, including across branches. Blank references permit distinct deliveries; use an invoice/delivery reference when available. There is no supplier master or fuzzy supplier-name matching.

## Atomic stock and provisional valuation

Migration `0012_receiving.sql` writes the receipt header, retained product/SKU/options, protected line costs, stock document/movements, value events and carrying values in one transaction. Any failed item, cost, subscription, branch or stock check rolls back everything. Posting holds the organization serialization lock before role checks and balance/value reads. The public manual-stock endpoint cannot impersonate receiving.

The costing policy implements the PRD's **proposed moving weighted average per branch** and remains subject to accounting-adviser/pilot validation:

- An actual receipt adds `received quantity × supplied unit cost` in exact integer paisa to that branch/variant's carrying value.
- A stock deduction removes the proportional current carrying value, rounded half-up to the nearest paisa. Full depletion removes the exact remainder, leaving zero value.
- Displayed average unit cost is rounded for readability. Carrying value remains authoritative; multiplying a rounded displayed average by quantity can differ by a paisa.
- An explicit transaction locks stock writers during migration cutover; a busy writer causes a safe migration failure that can be retried. Existing quantities are retained and valued using the current catalog reference cost (or zero when unknown), explicitly marked estimated. The cutover snapshot is retained, without inventing historical purchase costs.
- Opening/manual incoming stock uses catalog/current-average estimates. Unknown-source additions from the private prototype ledger remain estimated. INV-04 transfers now supply their retained dispatched values; linked returns still need their dedicated original-cost workflow. Receipt-only actual-cost stock is marked actual; mixed estimated stock stays flagged until depleted.
- Every new stock movement, including a deduction or manual adjustment, updates value in the same transaction. Historical receipt/valuation events cannot be edited. INV-04 transfers preserve dispatched costs. Future linked returns must preserve original costs as their PRD workflow is implemented.

Private RLS-protected tables store receipt intent payloads/costs, current carrying value, cutover snapshots and valuation events. No client role has schema/table/function access to those private records. Owner-only read RPCs return exact money totals as decimal integer strings; client BigInt arithmetic avoids JavaScript precision loss. Each unit cost is bounded to PKR 999,999,999.99 and each line to 1,000,000 units. No supplier payment, purchase order, tax accounting or accounts-payable entry is inferred.

## Retry recovery and history

Before sending, the browser retains the original receipt body/reference in session storage scoped to user/organization/branch. An uncertain response restores a retry-only state after reload; it reuses the original costs/reference rather than creating another receipt. Losing auth during an uncertain retry does not discard that intent. Keep the tab until resolved; this is not cross-device recovery. Definitive rolled-back validation failures allow correcting and resubmitting.

Receipt history supports branch, supplier/reference/receipt-ID search and 20-row pagination. Valuation search is separately paginated at 24 variants. Item selection is paginated at 24 variants. Supplier metadata and item labels stay unchanged when catalog details change. Posted receipts have no edit/delete controls; quantity discrepancies are handled by reasoned stock adjustments. Supplier-cost corrections or receiving reversals require a separately audited workflow; this milestone does not implement supplier returns or invoice correction accounting.

## Verification

- Production build/type checks and 25 unit tests passed, including exact BigInt multiplication/display beyond safe JavaScript numeric totals, invalid quantities/costs, duplicate variants and forbidden identity/total fields.
- All ten SQL suites passed with all migrations on disposable PostgreSQL. Receiving tests cover exact/reordered retry, changed-payload rejection, supplier reference uniqueness, atomic rollback, weighted cost, rounding, full depletion, zero-cost deliveries, unchanged catalog costs, immutable records, pagination, private cost isolation, manager branch scope, cashier/tenant/anonymous denial, expiry, archived branches and suspension.
- Real competing connections verified one-time concurrent receipt retries, no lost costs across distinct deliveries, duplicate supplier-reference rejection and a sale using the newly committed weighted cost after waiting on a receipt. Existing stock oversell, retry, repeatable-read and permission-revocation races still pass.
- A migration test seeds stock before valuation exists and verifies cutover quantity/value preservation and the estimated flag. Connected Supabase migration/receiving preflight also passed with all fixtures rolled back.
- Desktop and 360px synthetic UI checked: selection, exact 3 × PKR 100.25 = PKR 300.75 total, confirmation, signed-out error, no page overflow. Manager rendering excludes unit costs, money values and the valuation section. Preview route removed before release.
- Local/live access guard checks include both receiving GET and POST. Real activated-account acceptance, accounting-policy validation and full financial workflow journeys remain pilot checks. SMTP remains deferred.

Reproduce database regression and concurrency checks using `scripts/test-stock-postgres.mjs` and the isolated runtime setup in docs/STOCK_LEDGER.md. No production credentials are required.
