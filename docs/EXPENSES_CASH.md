# FIN-01 — Expenses & cash

Route: `/app/expenses`. Migration: `0017_expenses_cash.sql`.

## Operating workflow

Choose an accessible branch and organization-local day. Owners and assigned managers can record an expense with category, business date, exact PKR amount, cash/card/bank method, optional reference and description. Categories are rent, utilities, supplies, transport, maintenance, staff and other. Reference is informational, not a unique supplier-invoice identifier. Confirm the expense has not already been entered.

Completed records cannot be edited or deleted. Reverse the full original record with a reason, then post any corrected replacement. A reversal must match the original branch, category, business date, amount, method and reference; it cannot reverse a reversal or reverse an expense twice. For cash, confirm the outflow was erroneous or the money has actually been restored. Recording a reversal does not move money externally.

Owners, assigned managers and cashiers can see branch cash and record counts. Cashiers cannot see expense descriptions/categories or post/reverse expenses. Employees and unassigned users cannot access finance. Historical read access survives subscription expiry, organization suspension and branch archival; new writes are blocked.

## Cash equation

For each branch and local **posting day**:

`activity = initial cash payments + later cash credit collections - cash refunds - cash expenses + cash expense reversals`

`expected cash = explicitly entered opening float + activity`

`difference = physically counted cash - expected cash`

Initial cash payments include deposits on credit invoices. Unpaid credit is excluded. Cash sales use the net payment amount after change, not tendered cash. Card/bank sales, deposits, collections, refunds and expenses have no drawer effect. Legacy invoices without trustworthy retained payment records are excluded and counted in a visible warning. No synthetic legacy cash balance is created.

An expense's business date can be earlier than its posting day. Expense lists and category-filtered net totals use business date; cash outflow uses the server posting timestamp. Reversals retain the original expense date, while their cash offset occurs on the reversal's posting day. Organization-local midnight is inclusive and the next midnight is exclusive.

Counts are immutable branch-wide snapshots across all cashiers, not individual till closings. Each retains actor, reason, opening, source activity, expected cash, counted cash and variance. No float is carried forward automatically. The activity fingerprint plus latest-count ID prevents saving a preview after new cash activity or another count. A later snapshot may supersede an earlier review, but never rewrites it. Activity changes after the latest count are flagged even when the net cash total is unchanged.

## Integrity and limits

All writes acquire the existing organization mutex, then recheck role/grants, subscription and branch. The organization serialization revision is advanced before reading financial state. Expense/reversal/count records, private request intents and audit entries commit together. Stable request UUIDs replay only identical requests by the same actor; changed bodies fail. Permission is always revalidated, including exact retries. New writes are rate limited per actor/organization.

The browser retains uncertain requests in user/organization/branch-scoped session storage and retries the same UUID. It blocks a fresh action while the earlier result is unknown. A retry after navigation may belong to another date; the notice explicitly says so. No uncertain response is treated as a completed cash movement.

Tables have RLS, no client write privileges and immutable triggers. Private intent/fingerprint helpers are not executable or readable by clients. Security-definer RPCs have fixed empty search paths and explicit authorization. Server API validates origin, verified session, bounded strict input and body size; responses are private/no-store. Money is integer paisa and summaries are decimal strings to retain large totals exactly. Pages are bounded to 20 records with separate expense/count pagination; totals include all matching records.

## Verification and pilot boundaries

`npm test`, `npm run build`, and the disposable PostgreSQL harness cover amount/date/identity validation, cash sales/change, credit deposits and collections, cash refunds, noncash exclusion, backdated expense versus posting day, linked reversal conservation, count arithmetic/staleness/retries, local midnight boundaries, immutable records, direct-write denial, branch/tenant/role restrictions, suspension/expiry/archive guards and competing connections. The FIN-01 SQL suite is rollback-only and can run against the deployed schema without retaining fixtures.

The browser preview used labeled synthetic data at desktop and 360px, checked count preview and reversal confirmation, and was removed before publication. Real activated-account cash-count acceptance remains a shop pilot check. No bank/card transaction is initiated here. This is an operational reconciliation, not a bank ledger, audited accounting or tax compliance certification. Cash drops, bank deposits, drawer transfers, automatic opening carry-forward, shift-level till locking and payroll are outside FIN-01. Unrecorded movements must be explained in the count note. Adviser/pilot policy validation remains open; SMTP is deferred.
