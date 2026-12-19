# Retalivo implementation status

Source of truth: Retalivo_PRD_V1.1.docx. This is the first local implementation, not a paid-launch release.

## Current acceptance status — 2026-12-20

See [PRD acceptance journeys](ACCEPTANCE_JOURNEYS.md) for the current live and automated evidence. The dated milestone entries below retain their original scope; several earlier owner-acceptance checks have since passed. Live retail, stock, finance, founder MFA/trial, supervised attendance, correction/leave and report downloads are verified with labeled sample records. Credential-dependent staff/kiosk steps, genuine paid renewal, physical hardware and the remaining operational/commercial launch gates are explicitly pending. Do not interpret the older feature-by-feature notes as the current acceptance checklist.

## Implemented

- Responsive public marketing site, features, setup, proposed pricing, FAQ, contact/pilot route and separate legal routes.
- Supplied logo artwork preserved. Navy #0B1220, paper #F6F8FC, cyan #20D8E8 and indigo #615BFF semantic CSS tokens. System fonts avoid remote font dependencies.
- Explicit local demo: product creation/search, integer-paisa checkout, stock deductions, receipts, full returns with restored stock, cash expenses, manual team toggles, operational totals, CSV export and reset confirmation.
- Supabase SSR signup/sign-in, verification/resend and password recovery, cookie refresh, server-verified tenant workspace, organization onboarding and protected branch management. Server-validated pilot lead endpoint remains separate.
- Initial PostgreSQL tenant model with composite tenant foreign keys, unique idempotency keys and RLS. Default deny operational writes. Owner-only reads prevent exposing cost fields to other roles.
- Metadata, robots and configurable sitemap. Demo and sign-in are excluded from indexing. No invented testimonials or customer metrics.

## Production gates still open

B: Owner signup/recovery implementation, tenant onboarding, branch permissions, suspension/entitlement checks and rollback-only database isolation regression checks are delivered. Remaining: real verification/recovery email round trip, authenticated UI acceptance, invitation email delivery, broader role permissions, concurrency/load checks and deployment-domain/email-provider configuration.

C: Employee records and ATT-01 attendance capture are implemented, including hashed PINs, branch kiosks, manager entries, server timestamps and inactive-employee check-in denial. ATT-02 adds fixed shifts, rest days, breaks, overnight attribution, cutoff flags and daily review. Remaining: corrections, leave and filtered monthly/export reports.

D: Transactional checkout RPC with sorted product locks, branch ledger balances, concurrency tests, weighted-average costing, receiving, transfer dispatch/receipt, partial returns, credit customers, reversals and cash reconciliation. The browser demo is not this backend and must never be used as a real ledger.

E: Founder console, manual payment deduplication, subscription lifecycle, MFA, support-access audit, scoped exports/storage, monitoring, encrypted backups with tested restore, incident procedure and legal/retention review.

Commercial decisions remain open: final pricing, trial length, payment/contact channels, tax fields and invoice/returns policies. Do not advertise live capabilities until these gates pass.

## Running locally

`npm install`, then `npm run dev`. Open http://localhost:3000. `npm run build`, `npm run typecheck`, `npm test` verify the initial build.

Copy `.env.example` to `.env.local` only when connecting a reviewed Supabase environment. Keep the service-role credential server-only. No secrets are committed. Lead registration returns 503 until configured. Public business contact and legally reviewed policies must be supplied before live collection.

## Verification completed

- Production build and strict TypeScript check passed.
- Four domain tests passed: checkout totals/stock snapshots, oversell rejection, invalid/duplicate requests and CSV escaping/formula protection.
- Browser checked homepage at desktop and 360px; no homepage horizontal overflow at 360px.
- Browser completed a sale, observed stock reduce from 42 to 41, verified receipt and dashboard totals, then confirmed a full return.
- PostgreSQL migration was applied on 2026-12-04 to project yumaalbhhzsvzxhzmixl via the authenticated Supabase SQL Editor. All 11 tables were verified with RLS enabled; anonymous SELECT and authenticated INSERT privileges are denied on each. End-to-end tenant isolation, production auth and lead persistence still require integration testing.

References checked during implementation: [Next.js metadata](https://nextjs.org/docs/app/getting-started/metadata-and-og-images), [Supabase RLS](https://supabase.com/docs/guides/database/postgres/row-level-security), [server credential handling](https://supabase.com/docs/guides/database/secure-data).

## Supabase deployment state on 2026-12-04

Application schema 0001 was applied successfully. Following explicit approval, migration history was initialized and version 0001 / tenant_foundation was verified. GitHub integration is enabled for nsunny245/retalivo, working directory ., production branch main, with Deploy to production on. Settings persisted after reload. Preview branching is off (paid feature). Migration 0002_owner_onboarding deployed automatically after commit 987b65d; remote history shows 0001 and 0002. Application public Supabase connection is configured locally in ignored .env.local; no privileged tenant client is used. Operational retail/workforce workflows remain unfinished.

## Owner access milestone verification

- Production build/type checking and all seven unit tests passed.
- `npm run test:access` passed against the local server: unauthenticated API requests return 401; foreign-origin mutations return 403; protected organization pages redirect to sign-in.
- Browser inspected desktop/360px signup and recovery, and observed the signed-out guard.
- `supabase/tests/owner_onboarding.sql` passed on the connected project: verified-email requirement, bootstrap retries, cross-tenant RLS and RPC denial, direct-write denial, manager branch/cost/billing restrictions, plan branch limit, subscription expiry, suspension, archive/history behavior and membership revocation. All fixtures rolled back; zero test users remained.
- Supabase Confirm email and Email provider were verified enabled. Exact local verification/recovery callbacks were saved.
- Real email/password journeys still require the owner to use their own inbox and choose their password. The full Gate B and paid launch are not signed off. See docs/GATE_B.md.

## Public test deployment

Retalivo is live at https://retalivo.vercel.app on Vercel. Source commit 6684a8f was observed Ready; main pushes trigger builds. The official Supabase integration is connected only to Retalivo and provides server-side credentials through Vercel environment variables. Supabase Site URL and verification/recovery callbacks use the public domain. The public API access-guard checks passed and a labeled synthetic pilot-interest form submission succeeded. Homepage assets, desktop/mobile rendering and noindex metadata were verified. No new database migrations were needed; versions 0001 and 0002 are both applied. The real inbox/password verification and recovery acceptance test remains open.

## Staff invitation milestone

Owner-managed, email-bound staff invitations, assigned-branch grants, seven-day expiry, revocation, staff-slot limits and audited acceptance are implemented in migration 0003. Invitations are shared manually; automatic invitation mail and full employee lifecycle remain open. See docs/STAFF_INVITATIONS.md and docs/SMTP_WITHOUT_DNS.md.

## Employee record milestone

HR-01 profile create/edit/search/filter/deactivate, separate owner-only optional salary storage, retained records, immutable employee IDs, plan limits, audit and stale-edit protection are implemented in migration 0004. ATT-01 now integrates and tests inactive staff clock-in denial. See docs/EMPLOYEE_RECORDS.md.

## Attendance capture milestone

ATT-01 implements owner PIN setup/disable, expiring branch kiosks, persistent device/employee attempt limits, supervised owner/manager entries, append-only raw events and serialized check-in/out sessions. Migration 0005 and its rollback-only database regression passed before deployment. ATT-02 shift rules are now implemented. SMTP remains deferred by user request. See docs/ATTENDANCE_CAPTURE.md.

## Shift rules milestone

ATT-02 adds immutable shift rules, effective-dated employee scheduling, retained session snapshots and daily shift review. Overnight dates, grace periods, paid/unpaid break overlap, absence cutoffs and unresolved missing checkouts are calculated on the server. Migration 0006 and rollback-only acceptance tests cover branch permissions and lifecycle rules. New assignments start tomorrow or later; historical attendance is not rewritten. ATT-03 corrections and leave are implemented; ATT-04 reports and exports are implemented. See docs/SHIFT_RULES.md.

## Corrections and leave milestone

ATT-03 adds linked employee self-service, explicit branch reviewer grants, reasoned decisions, append-only attendance overlays and full-day leave approval/cancellation. Original attendance remains intact; daily shift review uses approved effective records. Migration 0007 and all six rollback-only database suites passed preflight. See docs/CORRECTIONS_LEAVE.md. SMTP remains deferred.

## Attendance reports milestone

ATT-04 adds daily/monthly attendance reports, branch/employee filters, confirmed hours, scheduled days, late/absence/leave totals, separate overtime, CSV and print styles. Migration 0008 preserves role/branch scope and approved effective records. See docs/ATTENDANCE_REPORTS.md. INV-01 catalog is now implemented. Real signed-in pilot acceptance remains open; SMTP is deferred.

## Product catalog milestone

INV-01 adds product styles, independent sellable size/color variants, tenant-unique optional SKUs/barcodes, exact PKR prices, protected owner-only costs, retained active/inactive status and branch stock reads. Existing product IDs and stock/sale references survive migration 0009. See docs/PRODUCT_CATALOG.md. INV-02 stock ledger posting is now implemented. SMTP remains deferred; real signed-in pilot acceptance is still open.

## Stock ledger milestone

INV-02 adds append-only stock documents, owner opening/adjustment posting, branch/variant history and reconciliation, exact retry references, stale-balance checks and a private six-kind posting primitive for later receiving/POS/returns/transfers. All nine SQL suites and real competing-connection oversell/retry/isolation checks passed on disposable PostgreSQL. See docs/STOCK_LEDGER.md. INV-03 receiving is now implemented. SMTP remains deferred.

Stock authorization also revalidates permissions after waiting for the organization lock (migration 0011), verified with a concurrent grant-revocation test.

## Receiving milestone

INV-03 adds supplier receipts, retained items, protected actual costs, atomic stock/value posting, duplicate/reference protection and provisional moving weighted-average branch valuation. Migration 0012 preserves preexisting quantities with explicitly estimated cost cutover. See docs/RECEIVING.md. All ten SQL suites and receipt/stock competing-connection tests pass. INV-04 transfers is now implemented; accounting-policy and activated-account acceptance remain pilot checks.

## Transfers milestone

INV-04 adds immutable drafts, source dispatch, unavailable in-transit stock, destination confirmation and documented damaged/missing transit adjustments. Dispatched values and estimated provenance follow goods atomically; managers are scoped to the appropriate branch and cannot read costs. Migration 0013, eleven SQL suites, 27 unit tests and real dispatch/receipt/sale races passed. See docs/TRANSFERS.md. Real two-branch authenticated UI acceptance and accounting-policy review remain pilot checks; SMTP is deferred.

## Stock count & reports milestone

INV-05 adds per-branch low-stock thresholds, scoped availability/transit reporting, immutable physical counts, configurable owner approval, strict snapshot validation, CSV preview/import and complete bounded exports. Historical movement reports reconcile opening/in/out/closing in the organization timezone. Migration 0014, 32 unit tests, twelve SQL suites and count/approval/sale/receipt/revocation races passed. See docs/STOCK_COUNTS_REPORTS.md. Next PRD feature: POS-01 checkout. Real activated-account acceptance and accounting-policy review remain pilot checks; SMTP is deferred.

## Checkout milestone

POS-01 adds branch-scoped SKU/barcode checkout, exact PKR totals, authorized discounts, recorded cash/card/bank payments, optional invoice customer details and immutable printable receipts/history. Invoice/payment/stock/retained COGS commit atomically in migration 0015. Build, 35 unit tests, thirteen SQL suites and complete checkout retry/oversell/price/revocation races passed. See docs/CHECKOUT.md. Next PRD feature: POS-02 returns & credit. Real activated-account/scanner/printer acceptance and accounting-policy validation remain pilot checks; SMTP is deferred.

## Returns & credit milestone

POS-02 adds linked partial/full returns with sold-quantity ceilings, refund quotes/methods, reasoned stock dispositions and original-cost restocking. Named branch customers support credit checkout, initial deposits, immutable later payments and derived invoice/customer balances. Net paid plus outstanding reconciles to net invoice under concurrent returns/collections. Migration 0016, 39 unit tests, fourteen SQL suites and real competing-connection checks passed. See docs/RETURNS_CREDIT.md. Next PRD feature: FIN-01 expenses & cash. Real activated-account financial journeys and adviser/pilot policy validation remain open; SMTP stays deferred.

## Expenses & cash milestone

FIN-01 adds branch expense categories/dates/methods/references, immutable linked full reversals and daily branch cash summaries. Cash includes actual initial payments/deposits and later credit collections, less cash refunds/expenses plus expense reversals; unpaid credit and noncash methods are excluded. Explicit opening floats and counted cash produce retained snapshot variances, with stale-source and competing-count protection. Migration 0017, 42 unit tests, fifteen SQL suites and expense/reversal/count/revocation concurrency checks passed. See docs/EXPENSES_CASH.md. Next PRD feature: REP-01 owner dashboard. Real activated-account cash-count acceptance and adviser/pilot policy review remain open; SMTP stays deferred.

## Owner dashboard milestone

REP-01 adds owner-only today/custom-range reporting, branch comparison and source drill-downs for net sales/invoices/returns/expenses/current credit. Gross profit uses retained net COGS; operating estimate subtracts recorded expenses, with return writeoffs separately visible. Current credit and stock alerts are distinguished from period metrics; effective attendance preserves correction/leave/cutoff rules. Missing and estimated costs are flagged rather than hidden. Migration 0018, 45 unit tests, sixteen SQL suites and snapshot/branch reconciliation checks pass. See docs/OWNER_DASHBOARD.md. Next PRD feature: REP-02 exports & receipts. Real activated-owner, load and adviser/pilot policy acceptance remain open; SMTP stays deferred.

## Exports & receipts milestone

REP-02 adds a shared authorized export centre for sales/linked returns, inventory, effective attendance, expenses/reversals and current credit balances. Complete bounded CSV and full print views share exact source totals, preserve filters/timezones/snapshots, guard spreadsheet formula injection and keep cost/value fields owner-only. Linked return receipts reprint retained snapshots without changing financial or stock records. Migration 0019, 50 unit tests and seventeen SQL suites pass, including unassigned-branch source activity, no-truncation limits and effective attendance agreement. See docs/EXPORTS_RECEIPTS.md. Physical printer/activated-account/load and adviser/pilot policy acceptance remain open; SMTP stays deferred. Remaining launch gates include founder/subscription administration, broader permissions review and operational security/backup readiness.

## Founder console & subscription lifecycle milestones

ADM-01 and SUB-01 add isolated MFA-enforced platform metadata, tenant suspension, immutable published plan versions, first-trial protection, manual payment claim/verification, global normalized reference deduplication, derived paid/grace/expiry phases, usage-checked limits and operational entitlements. Owner support requests require explicit time-limited consent for a single invoice; each founder read is audited and cost/salary access remains excluded. Migrations 0020/0021, 55 unit tests, eighteen SQL suites and new payment/trial/revocation races pass. See docs/FOUNDER_SUBSCRIPTIONS.md. No live founder role, plan price, trial or paid access is seeded. Specific founder approval and user-managed MFA enrollment remain required to enable actual console use. SMTP and operational/restore/load/adviser launch checks remain open.

## Security completion milestone

SEC-01/SEC-02 hardening adds request-specific enforced script CSP, dynamically rendered nonce-bearing pages, HTTPS/MIME/framing/permissions headers, private no-store responses, explicit Secure/SameSite session cookies, bounded streaming JSON and shared fixed-policy server-only rate limiting (migration 0022). Security acceptance checks RLS on application/private tables, pinned definer search paths, private limiter privileges, quotas/expiry and contended final-slot behavior. 57 unit tests, nineteen SQL suites and the financial/permission race suite pass; production dependency audit has zero known vulnerabilities. See docs/SECURITY.md for controls, hosting constraints, live verification, incident response and remaining account-holder/OPS/legal launch gates. No founder access or MFA credential is created automatically.

## Operations milestone

OPS-01 adds redacted runtime-fault aggregates, a minimal database-backed public readiness endpoint, MFA-founder operations status, ten-minute independent public probes, weekly synthetic recovery verification and an incident/rollback runbook. Migration 0023 preserves private telemetry and denies browser injection; health does not claim backup/SMTP readiness. Native PostgreSQL dump plus authenticated envelope encryption restored 79 tables/404 synthetic rows exactly, with matching RLS/grants and all twenty SQL suites passing on the restored database. Export/restore refuses overwrite/nonempty/remote targets; tamper, wrong-key/passphrase and cleanup checks pass. 58 unit tests and production build pass. See docs/OPERATIONS.md. User explicitly deferred production backup scheduling: live off-site backups, verified alert delivery and production RPO24h/RTO8h acceptance remain open; no live data backup, credentials or paid services are created.

## Performance milestone

PERF-01 adds repeatable five-shop SQL and controlled authenticated HTTP workloads, metric-only before/after reports, CI p95<500ms gates, real concurrent checkout and slow/lost-response retry tests. Migration 0024 adds invoice line/private-cost lookup indexes; the same invoice-heavy dashboard DB p95 improved from 372ms to 15ms without financial or permission changes. API handlers retain verified sessions while Proxy avoids duplicate API Auth checks (200 to 100 calls per 100 requests). Vercel execution is placed in Tokyo with Supabase. The expanded fixture includes 5,000 variants, 15,000 invoices, 125 employees, 3,750 attendance sessions and 500 credit invoices; controlled HTTP checkout/dashboard p95 were 161/201 ms. 59 unit tests, 21 SQL suites and production build pass. See docs/PERFORMANCE.md. Authenticated production-pilot SLA acceptance remains open; public live probes are reported separately and no live stock/payment fixtures are created.

PERF-01 deployment verification: Supabase 0024/index privacy checks and readiness pass; Vercel executes in hnd1. The expanded performance, recovery and availability GitHub workflows pass. Live public health p95 improved 1,554→876 ms and sign-in 676→303 ms with zero sampled failures; health remains above 500 ms and is not labeled an authenticated pilot SLA pass. Raw observations and remaining production acceptance are retained in docs/PERFORMANCE.md.
