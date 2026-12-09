# ATT-01 attendance capture

## Operator workflow

1. Open Attendance from the organization overview. Owners see all branches; managers see assigned branches. Employee and cashier login roles do not receive attendance management access.
2. An owner selects a branch and sets a 6–12 digit PIN for an active employee. A reason and confirmation are required; existing PINs cannot be viewed. PIN disable/reset is audited. Do not put the PIN into the reason.
3. An owner or assigned manager names and authorizes the physical branch device. The browser signs out of the dashboard before receiving the kiosk cookie and navigating to `/kiosk`. Authorization lasts 12 hours. Device credentials are not returned to browser JavaScript or placed in URLs.
4. Staff enter their employee ID and PIN and select check-in/out. The device cannot choose another tenant/branch. A receipt shows the recorded local time and clears after 15 seconds. PIN fields clear after every attempt. Retry an uncertain network result without changing the entry to reuse its request ID while the page remains open. Refreshing loses this in-memory retry ID; the server still rejects a duplicate open check-in or checkout without a session. No offline attendance is finalized.
5. Owner/assigned manager can record a current-time supervised entry with a reason. Backdating and alterations are not available here; corrections belong to ATT-03. They may close a retained inactive employee's open session but cannot check that employee in.
6. Kiosks can be revoked in Attendance, including during subscription expiry, or ended on the device. Expired/revoked devices, archived branches, expired/suspended organizations and lost authorizing membership/branch grants block kiosk use. Revocation does not erase raw events.

Keep the kiosk device supervised. A PIN does not prove physical identity and this web page does not lock the operating system/browser. Do not save staff PINs in a shared browser's password manager. Real operator signup/credential entry and pilot activation remain acceptance prerequisites; SMTP is intentionally deferred.

## Data and authorization

Migration `0005_attendance_capture.sql` adds public `attendance_sessions` and append-only `attendance_events`, with tenant composite foreign keys and owner/assigned-manager RLS. Events snapshot employee name/code, source, actor or kiosk, reason, request ID and server timestamp. Session state and raw events commit atomically; a partial unique index permits one open session per tenant/employee. Organization and employee locks serialize competing changes and request IDs make successful retries idempotent. Client timestamps are rejected. Event updates/deletes and direct session writes are denied. Open sessions block branch archiving and employee reassignment.

PIN hashes, hashed bearer device tokens and attempt counters live in `attendance_private`, with RLS and no client schema/table access. PINs use salted bcrypt (cost 10 via pgcrypto). Kiosk bearer tokens are generated from two random UUIDs, only their SHA-256 digest is stored. The browser holds an HttpOnly, SameSite=Strict cookie; production uses Secure and the `__Host-` prefix. The kiosk server client is always anonymous and uses only narrow bearer-authorized RPCs, never a service-role client or dashboard session.

Limits: 30 requests/device/minute and 5 failed PIN attempts/employee/10 minutes, shared across that branch's authorized devices. Unknown employee requests consume the device budget; other branches cannot lock out an employee through the employee counter. Failures return ordinary JSON so counter updates commit rather than roll back with an exception. Owner PIN reset clears lockout. Device registration and PIN/manual writes also have limits. No PINs/tokens are included in audit payloads or UI messages.

Ordinary owner/manager attendance reads remain available during subscription suspension/expiry. New attendance writes are blocked. Staff employee profiles and salary reads remain owner-only; the manager roster RPC returns only attendance-relevant name/ID/status/PIN-ready fields. Existing login memberships and employee profiles remain separate identities, supporting offline/PIN staff without requiring an email login.

## Verification

- Production build and 11 unit tests pass, including strict request validation, rejecting supplied timestamps/branches, PIN length and cookie options.
- `supabase/tests/attendance_capture.sql` passes with migration in one rollback-only transaction on the connected project. It tests PIN hashing, secret access denial, valid/wrong PINs, wrong branch, replay/body changes, duplicate check-in, checkout without an open session, current server timestamps, manager/cashier/tenant isolation, immutable raw events, deactivation and supervised cleanup, persistent employee/device limits, PIN reset, expiry/suspension, revoked creator permissions and ended/expired kiosks. All synthetic users, PINs, devices and entries roll back.
- Local anonymous and cross-origin access tests include `/api/attendance` and `/api/kiosk`.
- Desktop/360px fixture UI review covers forms, device revoke/end confirmation, unauthorized kiosk state, mobile overflow and console errors. Temporary preview routes are removed before deployment. No real PIN was created in this review.
- Simultaneous multi-connection load and a real signed-in operator/device cookie journey remain pilot acceptance checks; the database serializes writes and enforces one open session independently of the UI.

ATT-02 now adds scheduled shift dates and a separate daily review of late arrivals, break-adjusted recorded time, overtime and post-cutoff absence/missing-checkout flags. ATT-03 correction/leave approval and ATT-04 monthly/export reporting remain upcoming. Open sessions still have unresolved hours; payroll is not calculated. See SHIFT_RULES.md.

References: [PostgreSQL row locking](https://www.postgresql.org/docs/current/explicit-locking.html), [pgcrypto password hashing](https://www.postgresql.org/docs/current/pgcrypto.html).
