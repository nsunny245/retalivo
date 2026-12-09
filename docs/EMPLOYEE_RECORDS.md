# HR-01 employee records

Owners open **Employees** from the organization overview. Create an organization-unique immutable employee ID, name, optional contact, role, branch, join date and active/inactive status. Optional monthly salary is stored as integer PKR paisa in a separate owner-only table. Search by name/ID/contact and filter by status. Updates require a reason, deactivation requires confirmation, and stale versions are rejected. Records are retained rather than deleted.

All reads and changes use the authenticated tenant client. Both employee and salary RLS policies permit organization owners only. Managers, cashiers and employees receive no profile or salary read policy yet. No service-role credentials are used. The save RPC validates owner authority, organization/subscription state, active branch, active employee plan limit and edit version under a serialized organization lock. Employee IDs cannot be reused after deactivation. Profile changes are audited without automatically copying contact or salary into the audit payload. Do not put private details into the user-entered reason.

Employee profiles do not create or change login accounts, memberships or branch grants. Use Manage team for account invitations. Active employee records and non-owner login memberships each enforce the plan's staff limit independently; linking offline/PIN staff records to login identities and a unified entitlement model remains for workforce integration. There is no salary payroll calculation or payout.

HR-01 record management is delivered. Its attendance acceptance check (inactive staff cannot clock in) remains open until ATT-01 adds server-side attendance capture, hashed PINs, throttling, kiosk authorization and session integrity. No production clock-in endpoint exists in this release. Do not call the complete workforce milestone signed off.

## Verification

- Migration `0004_employee_records.sql` plus `supabase/tests/employee_records.sql` passed in one rollback-only transaction on the connected Supabase project, including the final rate-limit/duplicate-ID version.
- Tests cover expired/suspended write denial, owner-only salary, foreign-tenant and manager denial, direct salary-write denial, invalid role/branch, active staff limits, stale edits, permanent employee IDs, deactivation history and reactivation limits. Fixtures use random fake Auth users without passwords or email and are rolled back.
- Build and nine unit tests passed. Integer salary parsing, invalid dates/precision and missing change reasons are covered.
- Temporary local fixture page visually reviewed on desktop and 360px mobile. Search empty state, edit focus, deactivation confirmation and console logs checked; no horizontal overflow or browser errors observed. The temporary page was removed before deployment.
- Local anonymous/cross-origin API checks include `/api/employees`.
- Real authenticated owner browser acceptance remains open because inbox verification/SMTP and pilot subscription activation have not been completed.
