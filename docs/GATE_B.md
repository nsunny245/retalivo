# Gate B owner access and onboarding

This milestone implements verified account access, first-organization provisioning and branch management. It does not complete the workforce or retail pilot milestones.

## Routes and behavior

- `/sign-up`: owner registration with a 12-character minimum password and verification email/resend flow. Supabase handles hashing and auth request limits.
- `/sign-in`: cookie-based sign-in, followed by server-verified access at `/app`.
- `/forgot-password`, `/auth/callback`, `/update-password`: PKCE recovery in the same browser; callback destination is restricted to `/app` or `/update-password`.
- `/app/onboarding`: verified user creates one initial organization and branch atomically. Retried requests return the existing owned organization.
- `/app?org=UUID`: server loads only an authenticated membership. Unknown or unauthorized organization IDs receive the same unavailable response.
- `/api/onboarding`, `/api/branches`: same-origin writes, server verification, input validation and database authorization. No service-role credential is used for tenant operations.
- Branch creation and archival require ownership, active organization and unexpired trial/active/grace entitlement. Organization row locks serialize branch-limit checks. Archival preserves records, requires a reason and leaves at least one active branch. Branch changes are audited and limited to 20 per minute per owner/organization.
- Owners retain read access during subscription expiry or suspension. Managers see only granted branches; protected catalog costs and billing remain owner-only. Revocation is checked by RLS rather than client state.

## Commercial choices

Initial subscription is expired/read-only with proposed baseline limits of one branch and 10 staff. No trial duration is assumed and no paid entitlement is granted. Pilot activation still requires the future founder-console workflow; the application cannot self-activate subscriptions.

## Environment and auth settings

Use the public project URL and publishable key for server/user sessions as well as the browser. The private service-role key is not needed for these flows. `.env.local` is ignored and must never be committed.

For the local preview, Supabase Site URL is `http://localhost:3000`. Allow these exact redirects:

- `http://localhost:3000/auth/callback`
- `http://localhost:3000/auth/callback?next=/update-password`

For a deployed app, add the corresponding HTTPS callback URLs and set the real Site URL. Keep Confirm email enabled. The default Supabase email confirmation template using ConfirmationURL supports the PKCE callback. Open verification/recovery links in the same browser that requested them. Configure an email provider before public rollout; default Supabase email delivery can be restricted/rate limited.

## Migration and checks

`0002_owner_onboarding.sql` adds organization suspension status, scoped read helpers/policies and owner provisioning/branch RPCs. No destructive changes or real business seed records are included.

Run `npm test`, `npm run typecheck`, and `npm run build`. Database regression script: `supabase/tests/owner_onboarding.sql`. Run as postgres against an isolated development database with migration 0002 applied. It uses random IDs and `.invalid` emails inside one transaction, sets the authenticated role for checks and rolls back all fixtures. It tests verified signup requirements, bootstrap idempotency, cross-tenant reads/RPCs, denied direct writes, branch limits, manager grants/cost restrictions, expiry, suspension, archive retention and membership revocation. A final PASS result means every assertion completed; any SQL exception means failure.

A real verification-email and recovery round trip requires an inbox and a user-chosen password. Browser automation does not set credentials for the user. Until that round trip and security/concurrency checks pass, Gate B is not a production-launch sign-off.

References: [Supabase SSR clients](https://supabase.com/docs/guides/auth/server-side/creating-a-client), [Next.js Proxy](https://nextjs.org/docs/app/api-reference/file-conventions/proxy), [Supabase GitHub integration](https://supabase.com/docs/guides/deployment/branching/github-integration).

## Verified deployment

Migration 0002 was applied automatically through the native GitHub integration and appears alongside 0001 in the project migration list. The rollback-only SQL regression script returned PASS; a follow-up query confirmed zero fixture users remained. Desktop and 360px signup and recovery were inspected. `npm run test:access` passed its signed-out/cross-origin checks. Email confirmation is enabled, and both local callback URLs are saved. Email delivery and authenticated owner UI remain unverified until a real inbox/password round trip is performed.
