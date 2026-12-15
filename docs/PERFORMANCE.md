# PERF-01 performance testing

## Target and acceptance boundary

The PRD proposes p95 below 500 ms for ordinary reads under a pilot workload, plus concurrent-sales and slow-network testing. This milestone delivers repeatable database and authenticated HTTP workloads, bounded production observations, measured optimizations and CI regression enforcement. It does not infer production tenant API latency from a health endpoint. A signed-in active live pilot account/session has not been supplied to this run; production authenticated-pilot acceptance remains open. Existing account approval, MFA and commercial activation are not changed to manufacture that acceptance.

All bulk data, concurrent checkouts and delayed-response mutations run only in a newly created disposable loopback PostgreSQL instance. No fixture is uploaded to Supabase, no live stock/payment record is posted, and no real account credentials are generated or extracted. The only persistent database changes are the reviewed invoice-lookup indexes in migration 0024.

## Workloads and measurement

The invoice-heavy comparison uses five organizations, two branches each, 1,000 variants per organization, 3,000 two-line invoices per organization and reconciled opening/sale stock movements. Totals: **5 shops / 10 branches / 5,000 variants / 15,000 invoices / 30,000 sale lines / 40,000 movements**. Bulk synthetic history is seeded with test-only trigger suppression inside the disposable database, then normal triggers and constraints are restored. Totals and nonnegative stock are checked. Measured reads and all new posting/race tests use actual SQL functions, authorization, RLS and operational guards.

The expanded pilot also includes **125 employees / 3,750 attendance sessions / 7,500 attendance events / 500 credit invoices and collections**, with a seven-day owner dashboard. Fixtures cover cash/credit history and unscheduled attendance; this is not a full production data distribution, a maximum-year report/export benchmark or a claim that every optional report is covered.

Five concurrent clients each issue 20 requests per database scenario: 100 measurements each for checkout search, exact barcode lookup, product catalog, stock overview and owner dashboard. A first-query observation is recorded separately; it is not a guaranteed cold PostgreSQL/platform start. Warm samples still include first use on the other four connections. A two-second per-query deadline records cancellations as failures. Reports retain failure count, p50, nearest-rank p95 and maximum. There is no outlier trimming. Any failed request fails the enforced workload even if the successful subset is fast. The load model is a short closed-loop five-client burst, not a sustained RPS/soak/capacity certification.

The HTTP harness copies production source to a temporary ignored directory, builds a real Next.js production server using the installed supported Webpack compiler, and connects the actual Supabase SDK/verified-session calls to a loopback transport fixture. The fixture validates synthetic signed sessions and maps an allowlist of RPCs to real PostgreSQL connections with the actual authenticated/anonymous/service roles. The API's origin checks, streamed JSON validation, session verification, fixed database limiter and transactional functions run. No application authentication bypass or test endpoint is deployed. Test env contains only generated synthetic session material; no real `.env` file or credentials are copied. Files, child servers and database are removed afterward. The deployed build still uses the project's standard Turbopack build; compiler and provider/network differences remain explicit.

For each HTTP scenario, one warm-up request per shop is excluded and 100 requests across five clients are measured. A deterministic 40 ms response delay is applied to each Auth/RPC call. This is **controlled authenticated HTTP**, not real Supabase Auth transport, real-user geography, MFA or revocation acceptance. Unauthenticated requests must return 401 and cross-tenant requests 403. Counters prove how often Auth verification is called rather than relying on timing alone.

## Measured improvements

| Measurement | Before | After | Scope |
| --- | ---: | ---: | --- |
| Invoice-heavy owner dashboard DB p95 | 372.31 ms | 14.92 ms | Same synthetic five-shop profile; invoice indexes |
| Checkout HTTP Auth calls per 100 requests | 200 | 100 | Actual API/SDK path against controlled transport |
| Dashboard HTTP Auth calls per 100 requests | 200 | 100 | Actual API/SDK path against controlled transport |
| Expanded checkout HTTP p95 | — | 161.12 ms | 100 successful controlled requests |
| Expanded weekly dashboard HTTP p95 | — | 200.76 ms | 100 successful controlled requests |
| Expanded weekly dashboard DB p95 | — | 45.14 ms | Five concurrent owners |

The controlled API medians improved in the duplicate-Auth comparison; p95 varied between runs, including a higher dashboard p95 in that particular comparison. The stable result is the halved verification-call count, preserved permission checks and successful budget enforcement. Do not present all individual HTTP percentiles as an across-the-board improvement.

Migration 0024 indexes `public.sale_lines(organization_id,sale_id)` and `inventory_private.sale_costs(organization_id,sale_id)` with retained cost/estimate fields included in the latter. The dashboard counts and sums costs per invoice; foreign keys alone do not provide those lookup indexes. No query totals, cost ownership, table grants, RLS policies or financial records change. Ordinary small live tables permit a transactional index migration; a future large-table migration should plan concurrent construction separately instead of copying this locking choice blindly.

Proxy now refreshes sessions only where needed for read-only Server Component cookies and Auth routes. Writable API handlers already verify and refresh their own sessions with `verifiedSession()`; removing the redundant Proxy call removes one provider round trip per authenticated API request. No user identity is trusted from a custom header, and handlers still call `auth.getUser()` and enforce database authorization. Cookie handling, origin validation, rate limiting and response security headers remain active.

The observed live deployment originally routed through `sin1::iad1`, while Supabase is in Tokyo (`ap-northeast-1`). `vercel.json` places execution in `hnd1` alongside the database. Live region and before/after public measurements are verified after deployment. A region change does not eliminate client network latency or cold starts.

## Slow-network and concurrent checkout acceptance

With 600 ms artificial delay on each provider response, an authenticated checkout read completed in approximately 1.82 seconds. It remains successful; the 500 ms normal-transport budget is not applied to an intentionally degraded network. This simulates provider-response latency, not a browser bandwidth/packet-loss model or offline operation.

A checkout is committed in the database while its response is delayed by one second. The client aborts after 300 ms, then retries **the identical sale UUID and payload**. The retry returns the retained result: exactly one invoice, one payment, one movement and one unit deducted. This verifies an uncertain acknowledgement, not just two successful requests.

The actual stock-adjustment RPC establishes three available units. Twenty distinct HTTP checkout requests compete for them. Exactly three succeed and seventeen fail for insufficient stock; remaining quantity is zero and only three invoices persist. Existing two-connection races additionally verify identical retries, stale prices, revocation while waiting, valuation, returns, credit, expenses and lock serialization. These tests do not imply that writes meet the ordinary-read latency target.

## Reproduce and operate

Install the pinned disposable runtime as described in `docs/STOCK_LEDGER.md`, then run:

```sh
PERF_TEST=1 PERF_HTTP=1 PERF_EXTENDED=1 PERF_ENFORCE_TARGET=1 \
PERF_REPORT_FILE=/private/tmp/retalivo-pilot.json \
STOCK_TEST_RUNTIME=/private/tmp/retalivo-pgverify \
node scripts/test-stock-postgres.mjs
```

`PERF_COMPARE=1` additionally builds baseline Proxy code from commit `731e08f`; this requires that commit in local git history. It compares the Proxy verification behavior while keeping the indexed database constant. The separately saved database-before/after reports compare index effects on the same invoice-heavy seed. `.perf-work` is ignored and excluded from the root TypeScript project. Benchmark source copies exclude production env/credentials. Avoid running unrelated builds during timing measurement.

`.github/workflows/performance.yml` runs the expanded controlled workload and enforces every measured read p95 <500 ms, with zero request failures. It runs on main push, manual dispatch and Tuesdays at 04:43 UTC. It uses read-only repository permissions, pinned official Actions and no production credentials. Hardware/runner differences may change timings; investigate a regression rather than loosening the target or dropping samples. The existing recovery workflow also verifies all 21 SQL suites against restored data.

For bounded live observations:

```sh
PERF_REPORT_FILE=/private/tmp/retalivo-live.json node scripts/performance/live.mjs
```

This makes only 36 public reads, including two warm-up observations per endpoint, at modest concurrency (one at a time). It samples health and sign-in and records routing metadata without response bodies. Their figures are observations, not ordinary authenticated tenant acceptance. It records first-sample, p50/p95/max and failures and does not hide a missed 500 ms number.

An authorized operator can separately provide a mode-0600 session JSON file **outside the repository** containing their existing `cookie`, `org` and `branch`, then run the same CLI with `PERF_SESSION_FILE` and `PERF_ENFORCE_AUTH_TARGET=1`. The session is sent only to the exact production Retalivo origin for bounded checkout GET reads and never logged or saved in reports. Do not send credentials in chat, put them in command arguments or commit the session file. Invalid/expired sessions fail rather than producing a false pass. This optional mode measures authenticated checkout only; full live dashboard/role/geography and longer-duration acceptance require a controlled active pilot and agreed window.

## Evidence and remaining acceptance

`docs/performance/` contains metric-only JSON reports for the invoice-heavy baseline/indexed result, Proxy HTTP comparison, expanded pilot and bounded live observations. They contain no tenant IDs, sessions, passwords or business records. Local verification: **59 unit tests, 21 SQL suites, production build**, five-client workloads, slow-response retry and oversell checks pass. Supabase preflight/applied version, Vercel routing and GitHub workflow results are recorded after deployment.

The controlled pilot meets the proposed 500 ms read target for the stated fixtures. An actual authenticated production pilot, sustained load, cold-start sampling across regions, mobile bandwidth/packet-loss behavior and larger 20-organization growth profile remain explicit acceptance extensions. No public marketing performance promise is added. SMTP, founder grant/MFA, commercial activation and production backup scheduling remain at their previous status.

References: [Vercel function regions](https://vercel.com/docs/functions/configuring-functions/region), [Vercel region codes](https://vercel.com/docs/regions), [Supabase query optimization](https://supabase.com/docs/guides/database/query-optimization).

## Production deployment and CI evidence

Supabase migration **0024 / performance_indexes** is recorded. Readiness remained true and the applied index/privacy acceptance check passed with fixtures rolled back. Vercel deployed commit **0bc9b5d** successfully. Production response routing changed from **sin1::iad1** to **sin1::hnd1**. The local sampler's caller observed Singapore ingress; these are not representative measurements for every user's geography.

| Bounded public observation | Before p50 / p95 | After p50 / p95 | After failures |
| --- | ---: | ---: | ---: |
| Health (20 measured reads) | 787 / 1,554 ms | 441 / 876 ms | 0 |
| Sign-in (12 measured reads) | 395 / 676 ms | 234 / 303 ms | 0 |

The first post-deployment health observation was 2,416 ms; it is retained separately as firstSampleMs and does not establish a guaranteed cold start. Health p95 still exceeds 500 ms. Its endpoint includes the shared limiter and a readiness database probe; it is a public observation, not the authenticated ordinary-read acceptance workload. The data supports a reduction in this sample, not a global SLA or a guarantee that production tenant p95 is below 500 ms. No repeat-until-pass sampling or discarded failure/outlier was used.

Live authentication/origin and CSP/no-store checks passed after the Proxy change. GitHub's **Pilot performance verification run 49628277897**, **Operations recovery verification run 49628277880**, and **Production availability run 49628277869** all completed successfully. The performance workflow enforces zero failures and the <500 ms controlled read target against its expanded synthetic fixture. The recovery workflow reran all 21 suites on restored data.

Saved reports: `live-before.json`, `live-after.json`, `database-before.json`, `database-after.json`, `pilot-http.json` and `pilot-extended.json` under `docs/performance/`. Live authenticated pilot traffic, production hardware/load effects and a longer observation window remain required to close the production acceptance gate. SMTP/domain and production backup scheduling remain deferred by the operator's earlier instructions.
