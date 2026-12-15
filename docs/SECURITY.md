# SEC-01 / SEC-02 security completion

## Implemented controls

Every tenant request uses a verified Supabase session and database authorization; no tenant handler uses a service-role client. SQL suites exercise owner/staff/branch isolation, suspension/expiry, founder AAL2, owner-approved temporary support, permission revocation during lock waits, retained private costs/salary, safe exports and immutable financial/attendance audit. All application and private-schema tables require RLS; application security-definer functions pin an empty search path; the provider RLS event trigger pins pg_catalog. Future postgres-owned public functions have no default PUBLIC execution. New RPCs must grant execution deliberately.

Proxy generates a fresh unpredictable CSP nonce per response, forwards the policy into Next.js SSR and sets it on the response. The root layout waits for a request: marketing pages now render dynamically so framework and inline scripts receive valid nonces. This intentionally trades static-page caching for enforced script protection. Production does not allow script `unsafe-inline` or `unsafe-eval`. Inline styles remain allowed for existing React visualizations. Connect destinations are same-origin and the configured HTTPS/WSS Supabase origin. Object embedding, framing, camera, microphone, location, USB and payment APIs are disabled; MIME sniffing is blocked. HTTPS production responses set HSTS. Application/page/API responses are private/no-store, including error responses. Static assets remain outside session refresh.

Session cookies explicitly use Secure in production, SameSite=Lax and path=/. Supabase SSR's browser client needs readable session cookies to refresh tokens; they cannot be marked HttpOnly without replacing that architecture. Verified server identity and RLS remain mandatory. Local sign-out remains local-device scoped. No password/PIN/MFA recovery bypass is added; PIN hashes and current platform MFA controls remain unchanged.

JSON bodies are read as bounded byte streams; advertised size, chunked bodies, multibyte encodings and malformed UTF-8 cannot bypass bounds. Each route retains its existing 4–40KB limit. Requests exceeding it stop reading. Existing origin and Zod validation remain independent checks.

Migration 0022 adds an atomic database-backed request limiter shared by all Vercel instances. Only server credentials can execute its fixed-policy RPC; browser roles cannot inspect, change or reset counters. Vercel's overwritten X-Forwarded-For supplies the network subject. Its HMAC-SHA256 is stored, never the raw IP, email, request body or credentials. Limits are 240 API requests/minute, 120 kiosk requests/minute and 5 pilot-interest requests/15 minutes per network subject; each scope is independent. Counters reset at the saved deadline, capped counts avoid overflow, and bounded opportunistic cleanup removes up to 100 counters expired for over a day. Concurrent final-slot requests cannot both pass. A provider/limiter outage fails closed with a generic 503; exceeded limits return 429 and Retry-After. Shared shop networks share an IP quota, so pilot traffic should be observed before raising limits. Existing SQL action/PIN limits also apply. This is baseline abuse protection, not a volumetric DDoS or database-connection firewall.

Production limiter hosting is explicitly Vercel. A different host needs a reviewed trusted-IP adapter; it fails closed rather than trusting arbitrary forwarded headers. Local development skips only this perimeter limiter and still uses database permission/PIN/action guards. Server credentials remain server-only; the additional service client only calls the fixed limiter RPC. Never enable NEXT_PUBLIC for a server secret.

## Storage, exports and logs

No uploads, buckets, public object URLs or signed download URLs are introduced by this app. Storage remains closed until a scoped upload feature is designed and tested; tenant receipt/report downloads use verified database authorization instead. Every future bucket must be private and have organization/branch and operation-specific policies; a public bucket must never contain employee/customer information. Live posture verification checks bucket/public-policy exposure. All current exports remain scoped to permissions and defend CSV formula injection.

Application code does not log request bodies, auth headers, cookies, passwords, PINs, QR secrets, customer/employee data or database error objects. Errors use controlled messages; unexpected database failures are generic. Vercel/Supabase access logs remain provider-managed and need operator-approved retention. Do not introduce generic request or session dumps when debugging. The tracked-file credential-pattern scan is a review aid, not proof that no secret exists anywhere in git history. No credentials were printed or committed.

## Verification and boundaries

Run `npm test`, `npm run build`, and the disposable PostgreSQL harness in docs/STOCK_LEDGER.md. There are 57 unit tests and 19 rollback SQL suites; the harness also tests shared limiter contention and existing financial/stock/permission races. `scripts/check-security.mjs` checks response headers and that every delivered script matches a fresh CSP nonce. `scripts/check-access.mjs` checks authentication and cross-origin denial. Run those scripts against the Vercel URL after migration/deployment. Security tests on the real database roll back fixtures. npm's production dependency audit reported zero known vulnerabilities on 2026-12-15.

The production-build sign-in and demo hydrated and navigated under enforced CSP without console errors. Real-account enrollment and authenticated founder acceptance require the account holder; no founder is automatically granted. Provider SSL enforcement, Auth settings and storage/adviser observations must be recorded from the live dashboard, not inferred from local code. Provider-managed encryption is not a substitute for application authorization or independently tested encrypted backups.

SMTP/domain setup remains deferred. Approved retention/deletion policy, legal review, daily encrypted backups with demonstrated restore, monitoring/alerts and load acceptance are separate PRD launch gates. Do not describe this milestone as a completed independent penetration test or a full production-launch approval.

## Incident and rollback procedure

1. Record incident time, scope, deployment SHA and symptoms without copying secrets or private records into tickets.
2. For tenant-specific write incidents, use audited founder suspension after MFA. For broader incidents, the operator restricts Vercel traffic or rolls back to the last verified deployment. Preserve audit records.
3. Revoke confirmed compromised sessions/roles and rotate affected credentials through the provider's supported workflow. The account holder handles new credentials and MFA. Never disable RLS/MFA to restore service.
4. Verify migrations against code compatibility before a Vercel rollback. Migration 0022 is additive; do not delete business records, strip audit or roll database schema backward as a shortcut. A limiter outage deliberately blocks APIs until repaired.
5. Re-run SQL isolation/integrity and live access checks, reconcile affected financial/stock entries with append-only corrections, and document recovery evidence. Communicate externally only with owner approval and the minimum necessary details.
6. A destructive restoration must follow a separately demonstrated restore runbook, preserve an incident snapshot and obtain explicit approval. Backup/restore RPO/RTO are unverified until the OPS-01 exercise completes.

References: [Next.js CSP](https://nextjs.org/docs/app/guides/content-security-policy), [Supabase production security](https://supabase.com/docs/guides/security/production-checklist), [Vercel request headers](https://vercel.com/docs/headers/request-headers).

## Live posture observed 2026-12-15

Supabase migration 0022 is recorded and the deployed rollback-only security suite passed. Storage has zero buckets, zero public buckets and zero object policies. The inspected SQL connection uses SSL. Database SSL enforcement was enabled and its dashboard switch confirmed on, rejecting future non-SSL clients. Network IP restrictions remain open: no stable database-client allowlist has been supplied, and arbitrarily restricting dynamic deployment/migration clients would break access. Direct Postgres still requires database credentials; the application uses HTTPS APIs. No database password was changed. Provider Auth/adviser settings and real-account MFA acceptance are recorded separately when verified.
