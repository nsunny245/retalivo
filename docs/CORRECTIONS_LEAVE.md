# ATT-03 corrections and leave

At `/app/requests`, linked employees can request changes to their own attendance or full-day leave. Owners and assigned managers can record requests for offline staff. The owner links an existing verified team account to an employee and explicitly grants branch review access to selected managers. These links do not create credentials.

Owners review requests, including requests they recorded. Granted managers cannot decide their own requests or requests concerning their linked employee profile. Every submission, decision, account link, reviewer grant and leave cancellation requires a reason. The UI requires explicit confirmation before submission or approval. Reasons should contain only information necessary for the request.

Corrections can add missed sessions, change/complete existing sessions, void incorrect sessions and restore voided records through another approved revision. Original attendance events and timestamps remain unchanged. Append-only adjustments produce one effective version per record; daily shift review uses those effective versions. Approval checks the original version again and rejects stale or overlapping attendance. Closing a missing checkout through approval releases the operational open-session lock while retaining the original open record.

Full-day leave uses the shift start date for overnight shifts. Approved leave cannot overlap other approved leave or attendance. Clock-in is blocked on approved leave. Cancellation is a separate retained event; it does not erase the original approval. Leave has zero actual worked minutes; entitlement balances, paid leave valuation and payroll are outside this milestone.

Times are entered in the organization timezone. Nonexistent daylight-saving times are rejected. Corrections must be past attendance within 366 days and at most 36 hours long. Leave spans are limited to 366 inclusive days. Lists show the latest 200 accessible requests/records. ATT-04 now implements monthly filtering, CSV and print reports; see docs/ATTENDANCE_REPORTS.md.

Migration `0007_corrections_leave.sql` adds RLS-protected account links, reviewer grants, requests, adjustments and cancellation records. No direct authenticated table writes are granted. Mutations serialize through the organization lock and revalidate membership, branch and subscription. Expired subscriptions retain read access, withdrawal and access revocation; approvals and new requests require an operational subscription. Managers without approval grants cannot read another employee's leave reasons merely because they manage the branch.

## Verification

- All six SQL regression suites passed together under migration 0007 in a rolled-back transaction.
- `supabase/tests/corrections_leave.sql` covers employee isolation, forged identity, branch reviewer grants/revocation, self-review denial, immutable originals, stale revisions, overlaps, retry idempotency, effective shift totals, leave overlap/cancellation, clock-in denial, corrected open-session release, expiry and account unlinking.
- Desktop and 360px synthetic UI checked, including populated local times and explicit decision confirmation; no horizontal overflow. Temporary fixture route removed.
- Unit validation and HTTP signed-out/foreign-origin guards include the new API.
- Real activated-account browser acceptance and concurrent-load testing remain pilot checks. SMTP remains deferred by user request.
