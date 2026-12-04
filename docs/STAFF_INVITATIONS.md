# Staff invitations

PRD Gate B tenant onboarding now supports owner-created invitations for manager, cashier and employee roles, each bound to one active branch. Owners cannot invite additional owners through this workflow. Staff membership is separate from the employee record/attendance milestone.

Owners open **Manage team** from `/app`, choose an email, role and branch, and save an invitation. No invitation email is sent. Share `https://retalivo.vercel.app/app/invitations` manually with the colleague. They register and verify the exact invited email before accepting. A matching email alone without a confirmed Supabase identity is insufficient.

Pending invitations reserve a staff slot for seven days. Staff limits count non-owner memberships plus unexpired pending invitations. Organization/subscription locks serialize changes; acceptance rechecks the current limit, active subscription, organization state and active branch. Acceptance retries do not duplicate membership. Revoked, expired, wrong-email and unverified acceptance is denied. Direct client writes are denied, and invitation creation/acceptance/revocation are audited. Owners see invitation history; recipients discover only their own invitations through a narrow RPC.

An expired or suspended organization cannot change staff access. Existing memberships and history remain. Revoking an invitation does not remove an accepted membership. Reassignment, staff deactivation, multiple branch assignment UI, employee profiles, attendance and broader operational permissions remain future tasks. Owner-only cost/billing access is unchanged.

Migration: `0003_staff_invitations.sql`. Regression: `supabase/tests/staff_invitations.sql`, using rollback-only random fixture users with no passwords or outbound email. Preflight ran the migration and regression in a single rolled-back transaction on the connected Supabase project and passed. Build/type checks and seven unit tests passed. The form and revoke confirmation were visually reviewed with temporary local fixtures at desktop and 360px; the temporary preview route was removed. Real authenticated inbox acceptance remains blocked by the unfinished email-provider setup.
