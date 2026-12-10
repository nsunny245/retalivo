# INV-01 product catalog

Open Product catalog from the organization workspace. Owners create a product style (name, category, active status), then add one or more sellable variants. A standard item uses a single variant with size and color blank. Apparel can have independent size/color combinations, SKUs, barcodes, selling prices, unit costs and active flags.

The catalog supports case-insensitive name/SKU/barcode/options search, category and product-status filters, 24 styles per page and 50 variants per detail page. Category suggestions show the first 200 distinct values; any category can still be entered as a filter. The style card shows the price range across its retained variants. Detail pages show stock per variant and accessible branch. All quantities come from the stock movement ledger; catalog edits never write balances. New variants start with zero recorded stock. INV-02 now provides opening stock and reasoned adjustments through the Stock ledger. Receiving remains INV-03.

SKUs and barcodes are optional strings, canonicalized to uppercase with leading zeros preserved. Provided identifiers are unique within the organization, including inactive records. Size/color combinations are unique within a style, ignoring surrounding spaces and case. IDs remain stable when details change. No hard-delete action exists; deactivate/reactivate instead. Both the product and its variant must be active before a future checkout may offer that item.

Money is PKR stored as integer paisa, with exact two-decimal input, positive selling prices and nonnegative costs up to PKR 999,999,999.99. Unit cost is the catalog reference cost; it is not a moving weighted-average branch valuation or a historical sale cost update. Existing sale-line snapshots are unchanged.

## Access and migration

The shop owner manages the organization-wide catalog and costs. Assigned managers/cashiers can read the shared catalog and stock at assigned branches, including retained archived-branch history. Employee-only users cannot browse it. Managers/cashiers cannot edit the global catalog or read costs. Costs are physically isolated in the owner-only `product_costs` table and are not queried or serialized into non-owner page props. No new cost permissions are granted in this milestone.

Migration `0009_product_catalog.sql` groups each existing product into its own initial style, preserves every product ID and stock/sale reference, copies legacy costs to protected storage and removes the cost column from ordinary product rows before opening catalog reads. Case-insensitive SKU uniqueness is validated during migration; conflicting legacy identifiers cause a safe migration failure instead of silent renaming. New writes use owner-checked, subscription-gated RPCs serialized through the organization lock. Exact create retries reuse caller-generated UUIDs; version checks reject stale edits. Style edits invalidate old variant versions. Changes retain actor/action/reason audit events without automatically copying cost values into public metadata.

Expired or suspended organizations retain read access. Operational edits require an eligible unexpired subscription and active organization. Removing the last branch grant immediately removes a manager/cashier's catalog access. Anonymous requests, direct table writes and cross-tenant/style variant reassignment are denied.

## Verification

- Production build/type checking and 20 unit tests passed. Catalog tests cover identifier canonicalization, optional options, money precision/range, and rejected stock/privilege spoofing.
- `supabase/tests/product_catalog.sql` is rollback-only and verifies variant creation, retries, tenant-unique identifiers, option collisions, invalid input, direct-write denial, independent 7/3 variant balances, other-branch isolation, owner-only cost reads, manager/cashier browse, employee/other-tenant/anonymous denial, price/status edits, stale versions, inactive identifier reservation, stock retention, pagination, expiry, suspension and branch-grant revocation.
- All eight database regression suites also passed together under migration 0009, with fixtures rolled back. The onboarding cost-isolation fixture now uses protected cost storage.
- Migration preflight also seeds a legacy product/cost/stock record and verifies its IDs, price, protected cost and quantity survive migration. All synthetic fixtures roll back.
- Desktop and 360px synthetic catalog/forms reviewed; no horizontal page overflow or browser console errors. Cashier rendering excludes cost labels/values and edit controls. Temporary fixture routes removed before release.
- Signed-out and foreign-origin API guard checks include `/api/catalog`. Real activated-account browser acceptance and concurrent-load testing remain pilot checks. SMTP remains deferred.
