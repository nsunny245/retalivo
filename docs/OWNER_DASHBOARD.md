# REP-01 — Owner dashboard

Routes: `/app/dashboard` and `/app/dashboard/records`. API: `GET /api/dashboard`. Migration: `0018_owner_dashboard.sql`.

## Workflow

The organization workspace links to Owner dashboard for owners. Today is the default, in the organization timezone. Today, month-to-date and last-30-days shortcuts preserve the selected branch. Choose all branches or one branch, including archived branches, and a custom period of up to 366 days ending today or earlier. Refresh figures requests a new live snapshot; financial records are never changed by this dashboard.

Four period metrics show net sales, gross profit, recorded expenses and operating estimate. The financial bridge explains every subtraction. Net sales opens a combined invoice/return drill-down; separate invoice, return and expense source pages have full matching totals and 20-record pagination. Branch comparison preserves period filters and supports 20 branches per page. Source links lead to invoice/return activity, expense-day history or customer balances. Attendance links open the starting month's existing report; choose subsequent months there for longer periods.

## Accounting basis

- Invoice sales use finalized invoice totals after discounts, including credit invoices. Collections are not recognized as new sales.
- Linked returns reduce sales on the return posting date, even for older invoices. Zero or negative net period sales are valid.
- Net recorded COGS equals retained original invoice costs less original linked returned cost. Later catalog prices cannot reprice historic margin.
- Gross profit equals net sales less net recorded COGS.
- Expenses and linked expense reversals use their retained business date, consistent with FIN-01 expense reports. Cash posting dates remain separate. Corrected historical expense reports may change after a later reversal.
- Operating estimate equals gross profit less recorded expenses. It is explicitly not audited net profit.
- Damaged/discarded return writeoffs are retained separately. The dashboard shows the return writeoff and a further estimate after those writeoffs so they cannot disappear from the owner's view. This does not infer tax, depreciation, payroll, other unrecorded costs or a full general ledger.

Legacy invoices are included in sales using their retained cost records and identified as legacy. Estimated cost events are counted and visibly flagged. A missing sale/return cost record withholds profit estimates for the affected scope rather than inventing a zero cost. Recorded partial COGS remains visible with the missing-cost warning; affected branch profit cells are unavailable.

## Current snapshots versus period totals

Outstanding credit is the current balance across **all invoice dates** in the selected branch scope: invoice total less returns, less initial and later payments, plus actual refunds. It is independent of the dashboard date range. The source page includes nonzero or unreconciled credit invoices, customer links and complete balance totals. Reconciliation problems are surfaced, not silently clamped to zero.

Stock alerts reuse INV-05: active variants/styles at active branches with configured thresholds and on-hand quantity at or below threshold. The alert count is complete; the dashboard previews five positions and links to the full paged report. Transit is not available stock. Unset thresholds do not imply an alert.

Attendance reuses ATT-04 effective records, including approved corrections, voids, leave, shift rules and unresolved sessions. Longer date ranges are evaluated in chunks up to 31 days. Minutes are confirmed recorded minutes; unresolved durations are not inferred, pending cutoffs are separated and hours are not payroll. Attendance summary is capped at 10,000 employee-days. Above the cap, a clear narrower-scope message replaces attendance only; financial totals remain complete. Active employee count is current, independently of historical attendance dates.

## Security and consistency

Both public RPCs require organization owner membership, validate branch tenancy and dates, and expose costs only after authorization. Assigned managers, cashiers, employees, other tenants and anonymous users are denied. Private aggregation helpers cannot be called by client roles. No service-role application client is used, no financial rows are rewritten, and no new write privileges are introduced.

The overview is a stable read-only PostgreSQL statement snapshot, so financial totals, branch figures, credit, stock and attendance share the database snapshot. Drill-downs are separate fresh snapshots with visible timestamps; activity committed between requests may change a later drill-down. Expired/suspended organizations and archived branches retain owner read access. API responses and protected pages are private/no-store. Exact monetary totals are decimal strings and rendered with integer-paisa formatting.

## Validation and pilot boundaries

45 unit tests, production build and 16 rollback-only SQL suites verify source equations, credit/return/writeoff handling, expense reversal dates, branch isolation, pagination, local midnight boundaries, current versus period figures, legacy/missing cost warnings, denied staff/tenant access and effective attendance agreement. The disposable PostgreSQL harness also checks a reader cannot see an uncommitted expense and that branch totals reconcile after the expense commits. Desktop and 360px synthetic previews verify layout, empty states and drill-down scope links; the preview route is removed before publication.

Real activated-owner acceptance, shop accounting-policy validation and performance/load testing at larger tenant volumes remain pilot checks. SMTP remains deferred. REP-02 exports/receipts is the next PRD task; this milestone provides scoped on-screen drill-downs and reuses existing report links.
