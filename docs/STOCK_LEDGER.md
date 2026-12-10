# INV-02 stock ledger posting

Open Stock ledger from the organization or catalog. Select an accessible branch, search for a variant, then review its balance and movement history. Owners can post opening stock or signed adjustments with a reason and explicit confirmation. Opening stock is allowed only before the first movement for that variant/branch. Adjustments remain available for inactive variants so retained stock can be corrected. Archived branches are read-only. Assigned managers can read the ledger; cashiers retain catalog quantity access but do not see the full adjustment audit trail.

The browser posts a delta, never a replacement balance. Manual postings carry the expected current quantity; stale forms are rejected. Quantities are nonzero whole units, at most 1,000,000 per line, with 1–25 distinct variants per document and a total balance ceiling of 999,999,999,999 units. The screen posts one selected variant at a time. Manual posting is limited to 60 documents per actor/organization/minute, with successful retries excluded from that limit.

## Transaction and integration contract

Migration `0010_stock_ledger.sql`, with the authorization lock ordering in `0011_stock_authorization_lock.sql`, adds immutable stock documents and enriches the existing movement ledger with document/actor/reason, retained product/SKU/options, balance-after and a monotonic organization sequence. Current balances always sum the ledger. There is no writable balance cache. New movements require a stock document even for privileged insertion paths; pre-migration rows remain marked legacy, with historically unavailable actor/labels/balance-after explicitly identified.

`inventory_private.post_document` is the shared transaction primitive for opening, receipt, sale, return, adjustment and transfer movements. It checks sign, tenant, branch, actor role, active status, source identity, duplicate lines, quantity limits and nonnegative stock. It acquires the organization lock before revalidating actor permissions and updates that row before balance reads; stronger-isolation stale writers fail with a serialization error. A failed line rolls back the entire document, all movements and its audit event. Organization-wide serialization is deliberately conservative for the pilot; throughput tuning can retain the invariant later.

Only owner-checked opening/adjustment posting is exposed to authenticated clients. Receiving, POS, linked returns and in-transit transfers must call the private primitive inside their own validated document transaction, supplying a stable source ID. They must validate the financial/source document, costs, payments, return entitlement or transfer stage before calling it. These business workflows remain INV-03, INV-04 and POS milestones; the manual endpoint cannot manufacture a sale or receipt. Transfer dispatch/receipt can use separate branch postings under the same source, but conservation and in-transit state belong to the upcoming transfer workflow. This milestone does not calculate inventory valuation or fabricate a financial transaction from an adjustment.

A client-selected document UUID plus a canonical complete payload makes retries idempotent. Reusing a reference with changed details fails. A source can post each kind/branch only once. A successful replay can be read after subscription expiry, but revoked permissions still deny access. New postings require an active organization, eligible subscription and active branch.

Unconfirmed network responses retain the original payload and document reference in session storage scoped to user/organization/branch/variant. A reload restores a retry-only state. Retrying uses those original details even if the balance changed. Auth/permission failures do not discard an already-unconfirmed reference. A definitive rolled-back validation failure releases it for correction. This prevents an ambiguous response followed by refresh from issuing a new duplicate reference. Keep the original browser tab open until its pending posting is resolved; session storage is not a cross-device recovery service.

## History and security

Variant search is paginated at 24 rows; movement history at 50. Date ranges use the organization timezone and inclusive local dates, up to 366 days. For a selected variant, opening/closing/current reconciliation includes every kind even when the displayed history is filtered. IDs, reference, actor, reason and server posting time are retained. Renaming a product or changing its SKU cannot rewrite prior movement labels. No client table insert/update/delete or private-schema execution is allowed. Salary and cost data are not included.

## Verification

- Production build/type checking, 23 unit tests and local API authentication/origin checks passed.
- All nine SQL suites passed under the complete migration chain in a disposable PostgreSQL 17.6 instance. Stock acceptance covers six movement kinds, independent balances, retry/source deduplication, stale expected balances, atomic oversell rollback, immutable audit history, required documents for privileged inserts, retained labels after rename, pagination, date/kind reconciliation, role/branch/tenant/anonymous denial, expiry, suspension and archived-branch protection.
- Real competing connections verified: one last-unit sale succeeds and the other is rejected with no residual document; identical concurrent retry posts once; stale repeatable-read transactions fail serialization; competing manual adjustments reject the outdated expected balance; a branch grant revoked while another writer waits prevents that queued writer from deducting stock. These are concurrency tests, not a production throughput benchmark.
- Connected Supabase migration + stock acceptance preflight passed in a transaction with all fixtures rolled back.
- Desktop/360px posting and history reviewed. UI blocks oversized deductions, previews the proposed balance and requires confirmation. A synthetic pending reference was restored after reload and retained after an unauthenticated retry. Temporary preview routes removed before release.
- Real activated-account browser acceptance and full financial workflow journeys remain pilot checks. SMTP remains deferred.

To reproduce the isolated database checks without production credentials:

```sh
npm install --prefix /private/tmp/retalivo-pgverify --no-audit --no-fund embedded-postgres@17.6.0-beta.15
STOCK_TEST_RUNTIME=/private/tmp/retalivo-pgverify node scripts/test-stock-postgres.mjs
```

The script creates a fresh loopback-only database with synthetic Auth roles, applies all migrations, runs all rollback suites and races two connections. It stops and removes that database afterward. The external runtime is not an application dependency. References: [PostgreSQL locking](https://www.postgresql.org/docs/17/explicit-locking.html) and [embedded-postgres runtime](https://github.com/leinelissen/embedded-postgres).

## Receiving valuation integration

INV-03 now updates provisional carrying value atomically for each new stock movement and exposes owner-only valuation in Receiving. Actual supplier receipts use their retained unit costs; opening/manual incoming quantities remain estimated. See docs/RECEIVING.md for rounding, cutover and return source-cost requirements.

INV-04 now posts transfer dispatch/receipt through the same mutex and stock ledger, retaining dispatched source value and recording non-sellable transit losses separately. See docs/TRANSFERS.md.

INV-05 adds immutable physical-count workflows and reconciled movement/availability reports. When branch count approval is enabled, manual adjustments must use the reviewed count workflow. Counts retain ledger sequences to reject intervening movements even when balance returns to its original quantity. See docs/STOCK_COUNTS_REPORTS.md.
