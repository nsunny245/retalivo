# REP-02 — Exports & receipts

Routes: `/app/exports`, `/app/pos/[id]` (existing invoice receipts), and `/app/pos/returns/[id]`. Download API: `GET /api/exports`. Migration: `0019_exports_receipts.sql`.

## Report workflow

Choose sales & linked returns, inventory availability, effective attendance, expenses & reversals, or customer credit balances. Select one branch or all authorized branches. Period reports use the organization timezone, inclusive first local midnight and exclusive next midnight after the last day. Sales/expenses support up to 366 days ending today or earlier. Attendance supports up to 31 days, reusing the existing effective attendance rules.

Search sales by invoice, customer or event ID; filter by invoice/refund method. Collections are not new sales. Return method `none` means credit reduction without an external refund. Sales are positive and linked returns negative on their own posting date. Owners also receive retained signed COGS, return writeoffs and estimate/missing-cost flags. Missing costs remain blank rather than an invented zero.

Search expenses by category, reference, reason or event ID; filter category and method. Expense reversals are negative on the original expense business date, matching FIN-01 and REP-01. Their actual cash posting date remains separate.

Inventory is a **current** snapshot, with product/SKU/size/color search and configured low-stock filter. On-hand and transit quantities remain distinct. Carrying values and their estimate/reconciliation flags are owner-only. Existing inventory movement CSVs remain available from Stock counts & reports.

Credit balances are **current across all invoice dates**, independent of period filters. Search by invoice or customer/reference; choose open/unreconciled invoices or include settled credit invoices. Net paid + outstanding reconciles to net invoice. Exports retain customer/invoice IDs and original/return/net/paid/outstanding values. Reconciliation issues are preserved, not clamped away.

Attendance offers authorized employee selection and retains approved effective corrections, voids, leave, shift attribution, late minutes and unresolved checkouts. Blank minutes are unresolved, not zero. Overtime is recorded time, not payroll.

## Completeness, CSV and print

Each report is one stable read-only database statement snapshot. All matched records and totals are returned together, with a maximum of 5,000 records. Larger requests fail with a narrower-filter message; there is no silent truncation. The existing ATT-04 source safety cap also remains enforced.

The screen previews 50 rows per page. `Download complete CSV` includes every matching row, independently of preview page. `Open full printable report` renders every matching row and offers the browser print dialog. Printing a paged preview instead displays a direction to use the full report, preventing an apparently complete partial printout. Full print uses repeated table headers and wrapping rows in A4 landscape. Audit IDs and UTC event columns are omitted from print for legibility, while the complete CSV retains them. Browser/printer scaling may need local adjustment.

CSV uses UTF-8 BOM, CRLF records, quoted fields and escaped quotes, including embedded commas/newlines. Every text field, including names, references, organization/scope metadata and descriptions, neutralizes formula prefixes `=`, `+`, `-`, `@` after whitespace/control/BOM. Only canonical numeric fields bypass this text protection. Monetary CSV fields include exact PKR decimal strings and integer-paisa columns; conversion uses BigInt, not floating point.

CSV has one header, labelled `RECORD` rows and one `SUMMARY` row even when no records match. Filter/scope/timezone/snapshot metadata is retained; SUMMARY also includes all named totals as JSON. Exclude SUMMARY when summing RECORD rows to avoid double counting. Very large numeric values may exceed spreadsheet software precision: preserve/import integer-paisa columns as text when necessary; raw CSV values retain every digit. New downloads or print views are fresh snapshots, so intervening postings can change later totals.

## Receipts

Existing invoice print/reprint is preserved, with owner costs excluded from the customer printout. Each return in linked invoice history now links to a dedicated saved return receipt. It shows original invoice, immutable return ID/time/branch/actor/reason, returned item snapshots, quantities and dispositions, return value, credit reduced, external refund method/reference and refund amount. Its database payload contains no cost fields for any role. Printing/reprinting never posts another return, refund, payment or stock movement. This does not infer tax-invoice or credit-note certification.

## Authorization and retention

Owners can export their own organization. Assigned managers can export allowed branch sales, inventory, attendance, expenses and credit balances without cost/value fields. Cashiers can export authorized branch sales and print scoped invoice/return receipts; other report kinds are denied. Employees, unassigned branches, foreign tenants and anonymous clients are denied. All-authorized scope is filtered on every source row, including actual activity in unassigned branches. Expired/suspended organizations and archived branches retain authorized historical reads.

No service-role tenant client, public file URL or stored downloadable object is introduced. Each download and print request revalidates session and database permissions. Responses are private/no-store with safe fixed filenames and nosniff headers. Strict filters reject irrelevant combinations instead of silently ignoring them. Existing RLS and immutable write rules remain intact; no new operational write privileges are granted. Files can contain personal information, so share only with authorized recipients.

## Verification and remaining pilot checks

50 unit tests and 17 rollback-only SQL suites cover exact signed totals, method/category/date/search filters, complete reports over a preview page, rejection over 5,000 rows, current versus period semantics, approved effective attendance agreement, owner-only cost fields, unassigned-branch activity, tenant/staff/anonymous denial, expiry/archive reads and repeated return receipt integrity. Existing race tests remain green. The production build and anonymous/origin guard suite are required before publication.

Labeled synthetic browser review checks desktop/360px preview, all 60 rows in the full print view, return receipt layout and a real browser CSV download. The downloaded file is parsed independently to confirm 60 unique records, exact 60,000-paisa summary and neutralized formula text. Synthetic preview routes are removed before publication. Physical printer/PDF pagination, actual activated-account pilot acceptance, large-tenant load and adviser policy validation remain pilot checks. SMTP stays deferred.
