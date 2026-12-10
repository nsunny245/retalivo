# INV-05 stock count & reports

Open Stock counts & reports from the organization, stock ledger, Receiving or Transfers. Availability shows on-hand quantities separately from unavailable incoming/outgoing transit, optional branch/variant low-stock thresholds and owner-only provisional carrying value. Owners can view all branches; managers see only assigned branches, including in all-branch reports and exports. Archived branches and inactive variants remain labeled in historical/current availability, but do not produce low-stock alerts.

## Counting and approval

Choose one active branch. Select up to 25 items from the current report page, enter physical whole-unit counts and a discrepancy reason, then confirm. The retained record includes branch/product labels, original quantity, physical count, ledger sequence, actor and time. Counts adjust on-hand stock only, never goods in transit. Each line supports 0–999999999999 units, with an absolute variance no greater than 1,000,000 units.

Owner settings configure count approval per branch. Approval defaults off, preserving existing owner adjustment behavior: owners/assigned managers can post reasoned physical counts immediately. When enabled, counts remain pending until an owner explicitly approves or rejects them with a reason. Owners may review their own counts; P0 does not impose a second-person rule. The older manual-adjustment endpoint cannot bypass an enabled approval policy. Opening stock remains a separate owner-only initialization operation.

Approval applies every variance in one transaction with the stock ledger and provisional valuation. Any stale/invalid line rolls back the entire posting. Both original balance and last ledger sequence must match, so intervening movements that return to the same balance still invalidate a count. Reject stale counts and take a fresh physical count; approval never rewrites a snapshot. Zero-variance counts retain their decision without inventing stock movements. Posted records and decisions cannot be edited/deleted; corrections require another reasoned count.

The policy is retained at submission. A pending approval-required count still requires owner review if the current policy later changes. Organizations/subscriptions and relevant branches must remain active for new writes. Suspended/expired organizations and archived branches retain report/history access. Owners control thresholds and policy; managers cannot change them or approve counts. Private intent records and posting helpers are not accessible to client roles.

## CSV import

Use exactly two columns:

```csv
sku,countedQuantity
LIN-S-BLU,12
LIN-M-BLU,0
```

Upload a CSV or paste its contents, then select Preview CSV. Preview changes no stock. SKU resolution is case-insensitive within the selected organization. Existing active or inactive variants with a SKU can be counted; use the manual picker for variants without SKUs. Import does not create catalog products or set prices/costs.

The preview identifies row-level errors for malformed CSV, missing/duplicate/unknown SKUs, invalid counts and excessive variances. Any error blocks the whole import. Valid rows retain server-read balance/ledger snapshots and must all be submitted together. Stock movement after preview invalidates submission or later approval. Imports are limited to 25 data rows / 32 KB per submission; split larger counts into explicit reviewed batches. Blank lines are ignored; empty data records are invalid. Quoted fields, escaped quotes, CRLF and UTF-8 BOM are supported.

Each write has a stable UUID. Exact retries return the saved result; changed data under the same reference is rejected. The browser retains uncertain writes in session storage scoped to user/organization/branch or count. Network/auth failures keep the original intent for retry. This is tab-local recovery, not a cross-device queue. New counts are rate-limited to 30 per actor/organization/minute.

## Reports and exports

Availability supports branch/all-authorized-branches, text and low-stock filters. Unset thresholds do not alert; a threshold of zero alerts on zero stock. On-hand totals cover all matched rows, while transit is shown per branch/direction and is never included in sellable availability. Do not sum incoming and outgoing transit together across branches as if they were different goods.

Movement reconciliation uses one selected branch and inclusive local dates in the organization's timezone, up to 366 days. Each variant reports opening balance, total incoming, total outgoing, closing balance, current balance, movement count, net adjustments/transfers and the reconciliation check. All movement kinds are included: `opening + incoming − outgoing = closing`. Current balance may differ from closing because of later movements. Retained detailed movement history remains in Stock ledger. Historical accounting value is not inferred from current costs.

Reports use 50-row pages; count history uses 20-row pages. CSV export reads all matching rows in one database snapshot, up to 5,000. Larger exports fail explicitly and require narrower filters, rather than silently truncating. Exports include timestamps, timezone and branch context, neutralize spreadsheet formula prefixes and use private/no-store responses. Manager exports omit monetary columns as well as being scoped in the database. Owners see current provisional value, estimate/reconciliation flags; the moving-average accounting policy still needs adviser sign-off.

## Verification

- Production build/type checks and 32 unit tests passed, including CSV syntax/duplicate/count validation, request spoofing and formula-safe exports with manager cost omission.
- All twelve SQL suites passed on disposable PostgreSQL. INV-05 covers immediate manager posting, owner approval/rejection, duplicate retries, legacy-endpoint bypass denial, unchanged counts, stale/ABA snapshots, per-row import errors, all-or-nothing invalid-item rollback, exact stock/value changes, history reconciliation, threshold versioning, lifecycle restrictions and branch/tenant/role isolation.
- Competing connections verified one-time count/approval retries, count versus sale, stale import versus supplier receipt and manager grant revocation during the lock wait. Previous inventory/receiving/transfer races still pass.
- Connected Supabase migration and acceptance preflight passed with synthetic fixtures rolled back.
- Synthetic desktop/360px UI review verified selection, physical count variance, CSV input, signed-out preview protection, responsive tables and no page overflow. Manager rendering omits costs, owner settings and approval controls. Temporary preview route removed before release.
- Local anonymous API/origin/redirect checks passed. Production migration/access verification follows deployment.

Real activated-account physical-count/approval/export journeys and accounting-policy acceptance remain pilot checks. No production stock, credentials or real employee records are created by the rollback fixtures. SMTP stays deferred.
