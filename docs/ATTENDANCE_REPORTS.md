# ATT-04 attendance reports

Open `/app/reports` from the organization, attendance, shifts or requests navigation. Owners can report across their organization; managers can report only across assigned branches. Choose a daily date or a calendar month, then optionally filter by branch and employee. Archived branches and historical employee assignments remain available. Employees/cashiers cannot use this manager report or its CSV endpoint.

The summary and employee totals show scheduled days/time, confirmed worked time, late days/minutes beyond grace, absences after cutoff, approved leave on scheduled dates and separately recorded overtime. Upcoming schedules and shifts awaiting cutoff remain visible. Scheduled days include approved leave and upcoming shifts but exclude rest days. Approved correction revisions replace prior effective records without duplicating hours; voided records are excluded. Leave reasons and salary data are not included.

Unresolved rows never infer a checkout. Confirmed totals exclude unresolved matched shift rows until corrected. Unscheduled sessions appear separately with their closed duration, no automatic break deduction and no overtime/pay inference. An unmatched scheduled row can be flagged alongside an unscheduled session; worked time is counted only on the session row. A full-day leave without a scheduled shift does not create a scheduled leave-day count.

CSV contains every filtered detail row with explicit minute values, status, organization, period, timezone, generation timestamp and unscheduled UTC timestamps. UTF-8 BOM supports spreadsheet opening, quotes protect delimiters/newlines and formula-like text is neutralized. CSV and screen use the same database function and totals definitions. Downloading refreshes the database snapshot; approvals made since the screen loaded can appear in the download. Refresh the page to compare current data.

Printing uses landscape A4 styles, repeating table headers, wrapped cells and hidden filters/actions. Receipt-only hiding is scoped to receipt pages. Users can choose a printer or Save as PDF in their browser; no server PDF service is required.

Migration `0008_attendance_reports.sql` adds two stable, security-definer read RPCs with an empty search path and explicit tenant/branch/role checks. No additional table write access is granted. Read access survives subscription expiry. Each report uses one statement snapshot and server time. Requests span at most 31 days and at most 10,000 detail rows; larger reports fail with a narrower-filter prompt instead of truncation. Owner/manager employee filter options contain only attendance identity fields from accessible current or retained history.

## Verification

- Production build/type checking and 18 unit tests passed. Report tests cover invalid/leap/calendar dates, resolved/unresolved totals and CSV escaping/formula protection.
- Rollback-only `supabase/tests/attendance_reports.sql` verifies correction recalculation, separate overtime, absence cutoff, missing checkout, 31-day future rows, more than 100 unscheduled sessions, leave after void, all-branch owner and assigned-branch manager scope, employee/other-tenant/anonymous denial and expired read access.
- Desktop and 360px synthetic UI reviewed, daily/monthly switching checked, no page overflow or browser console errors. Print CSS inspected through a temporary screen fixture using the same print rules, including full table widths. The in-app browser's native print action timed out, so physical printer/PDF output remains a browser acceptance check. Temporary fixtures removed before release.
- Local/live signed-out checks include the report download endpoint. Real activated-account UI acceptance and concurrent-load testing remain pilot checks. SMTP remains deferred.
