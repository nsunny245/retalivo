# ATT-02 shift rules

Open Attendance → **Shift rules & review**. Owners manage all branches in their organization; managers manage assigned branches. Other login roles do not receive shift management or review access.

## Setup and daily use

1. Save a named shift template: start/end, weekly rest days, late grace, cutoff minutes after shift end, early check-in allowance and optional fixed break window (paid/unpaid). End before start means overnight. Equal times are rejected; breaks must lie wholly within the shift. Up to six rest days and one scheduled break are supported.
2. Assign an active employee at that branch. New assignments begin tomorrow or later, within one year, and cannot precede their join date. A reason and explicit replacement confirmation are required. The assignment replaces all future schedules from that date onward; an optional last day is inclusive. Previous rules do not resume automatically.
3. Stop scheduling after a selected day (today or later). Subsequent unstarted assignments are cancelled and retained. Changes cannot remove shift dates that already have captured attendance, including an early check-in for tomorrow's shift.
4. Review one shift date. Overnight sessions retain the date the shift started, even when checkout happens next morning. Unscheduled attendance is shown separately. Existing pre-migration attendance is not assigned retroactively. Refresh the review to update time-based flags; the page shows its calculation time.
5. Archive a template to prevent new assignments. Existing schedules continue with the original rules. Create and assign a new template to change rules; saved templates cannot be edited or deleted. Schedule changes are audited.

New templates and assignment changes require active organization/subscription access. Retained schedules/reviews remain readable during expiry/suspension. Deactivating an employee, moving them to another branch or archiving a branch stops later unstarted schedules, while retaining historical/captured shift dates. Reactivating an employee requires a new schedule assignment. An open attendance session still blocks branch archiving or employee reassignment under ATT-01.

## Calculation rules

- ISO rest days are based on the shift's start date (Monday=1, Sunday=7). An overnight Sunday shift uses Sunday's rest-day rule.
- Check-in matches a scheduled non-rest shift from its start minus the configured early allowance up to, but excluding, its end. If adjacent windows overlap, an already-started shift takes priority. Session snapshots retain assignment, shift date, name, timezone, start/end, break and cutoff rules. Checkout never changes that attribution.
- Late minutes are the rounded-up minutes **beyond** the grace allowance. At the exact grace boundary lateness is zero.
- Closed attendance time uses actual elapsed timestamps, including recorded early/late presence. An unpaid scheduled break deducts only its overlap with each recorded presence interval. Paid breaks are not deducted; split sessions are not charged for a break they did not overlap. Overtime is closed recorded time above scheduled net time and is not automatically paid.
- Any open session makes the day's recorded/overtime totals unresolved. After shift end plus cutoff it is flagged **Missing checkout**, without inventing an end time or duration.
- No attendance means **Awaiting cutoff** until shift end plus cutoff, then **Absent**. A rest day is never marked absent. Unmatched attendance overlapping the relevant window is flagged for review rather than silently treated as absence.
- Timezone is captured in the immutable template. PostgreSQL timezone conversion handles real elapsed durations; nonexistent daylight-saving wall times are flagged **Timezone needs review** rather than inferring absence. Repeated fall-back times follow PostgreSQL's standard-time interpretation. Review totals are attendance information, not payroll or legal working-hour determinations.

## Data and safeguards

Migration `0006_shift_rules.sql` adds `shift_templates`, `shift_assignments` and `attendance_shift_sessions`, all with tenant/branch-scoped RLS and no direct client writes. Normal writes serialize using the existing organization lock. A trigger rejects overlapping employee schedule dates; immutable template and snapshot triggers prevent changing captured rules. Lifecycle changes retain prior schedules and audit reasons. Managers receive only attendance-relevant employee fields; salary/contact permissions are unchanged. Client-supplied calculation timestamps are not accepted by the public review RPC.

The UI displays the latest 100 templates, 250 assignment history rows and 100 unscheduled sessions for the selected local date. Daily review calculations use all assignments applying to that date. ATT-03 now supplies approved correction overlays and full-day leave recalculation. ATT-04 now adds monthly filters, CSV and print reports; see docs/ATTENDANCE_REPORTS.md. SMTP remains deferred by user request.

## Verification

- Production build and 13 unit tests pass. New tests cover overnight break boundaries, invalid schedules, spoofed timezone, date ranges, local-day conversion and leap-year handling.
- `supabase/tests/shift_rules.sql` uses rollback-only synthetic users/employees and deterministic attendance times. It verifies overnight attribution, exact grace/cutoff boundaries, rest days, open-session flags, actual break overlap, split sessions, paid breaks, overtime, unmatched review, daylight-saving gaps/fallback, immutable snapshots, future-only scheduling, replacement/end history, branch closure/deactivation, manager permissions, cashier/tenant denial and suspended writes.
- All five SQL suites (onboarding, invitations, employees, attendance and shifts) also passed together under migration 0006 in a single rolled-back preflight transaction.
- Desktop and 360px fixture UI reviewed: no horizontal overflow or console errors; missing-checkout totals stay visibly unresolved; archive confirmation is present. Temporary fixture routes are removed before deployment.
- Anonymous and foreign-origin HTTP access checks include `/api/shifts`.
- Real activated-account browser acceptance and concurrent-load testing remain pilot checks. Existing verified-email and pilot activation requirements are preserved; SMTP was not changed.

Reference: [PostgreSQL handling of invalid/ambiguous timestamps](https://www.postgresql.org/docs/current/datetime-invalid-input.html).
