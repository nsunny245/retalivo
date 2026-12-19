# PRD acceptance journeys — 2026-12-20

This is the current acceptance record for PRD v1.1. Older milestone documents describe what was known at their deployment date; their pending live-owner checks are superseded only where evidence below explicitly closes them. This is a supervised pilot, not paid-launch approval.

## Journey status

| PRD journey | Verified evidence | Still required |
| --- | --- | --- |
| J1: visitor → verified owner → organization → employee → first sale | Existing verified owner, organization/branches, two sample employees, active trial and live RT-00000001 checkout/receipt verified. | Fresh signup/verification/recovery inbox round trip with the intended SMTP provider. Existing owner access is not evidence of fresh email delivery. |
| J2: employee PIN → attendance → correction → monthly export | Live supervised check-in/out; approved correction revision; original raw events retained; one-day shift assignment and approved scheduled leave; monthly CSV downloaded and independently reconciled. SQL covers PIN hashing/throttling, kiosk scope, duplicate check-in, overnight/late/absence, manager review and denied roles. | Account holder must enter a new employee PIN and approve the dedicated kiosk authorization. Separate verified staff accounts are needed for live manager/cashier/employee sign-in and employee self-service acceptance. |
| J3: branch → transfer dispatch → destination receipt → consolidated report | Live sample second branch, immutable draft, dispatch/transit exclusion, receipt with documented damaged mug, zero remaining transit, source/destination reconciliation and all-branch valuation verified. | Real shop pilot observation. |
| J4: cashier sale → receipt → partial return → reconciliation | Live owner checkout, receipt, partial cash return, credit checkout/deposit, credit-reducing return, later collection, overpayment rejection and invoice/customer/stock reconciliation pass. SQL covers cashier/manager branch scope and owner-only financial fields. | Separate verified cashier account and actual scanner/physical-printer checks. Owner session is not cashier-role UI evidence. |
| J5: founder verifies renewal → plan updates → audit | Live founder AAL2 access, trial publication/activation and audit verified. Fresh isolated billing suite and races pass for approval, duplicate references, grace/expiry, entitlements and founder revocation. | Approved paid plan/payment channel and genuine externally received payment. No fictional production payment claim or verification is recorded. |
| J6: foreign tenant/branch URL/API/export/file denied | Fresh 21 SQL suites include role/tenant/branch isolation, scoped exports, owner-only costs/salary, MFA, support consent and revocation. Live HTTP checks pass anonymous API denial, foreign-origin mutation denial and protected-page redirect. Downloads use authenticated API responses; no public storage buckets are introduced. | Separate real restricted-role sessions for browser acceptance; future upload/storage features need their own scoped policies. |

## Live retained sample records

- Okara city and SAMPLE Transfer Branch belong to the existing test shop. The sample branch uses the second of two trial branch slots.
- Products: SAMPLE-TEE-M-BLUE and SAMPLE-MUG-STD. Final stock after receipt/transfer/count testing: Okara 19 T-shirts / 8 mugs; sample branch 2 T-shirts / 2 mugs. Zero transit; all four positions reconcile. Recorded carrying values total PKR 21,735, including estimated opening costs. The documented synthetic transit damage is PKR 262.50. Count changes are -1 mug / +1 T-shirt.
- RT-00000001: original PKR 3,500, linked return PKR 500, net PKR 3,000 paid. RT-00000002: original credit PKR 1,000, deposit PKR 200, credit-reducing return PKR 500, later cash collection PKR 300; final net/paid PKR 500, outstanding zero.
- Synthetic expense PKR 100, full linked reversal PKR 100, replacement PKR 75. Cash snapshots retain an intentional PKR 5 shortage and later balanced recount: float 1,000 + net activity -75 = expected/count 925, difference zero. Counts do not move cash.
- SAMPLE Employee One's original 16 December raw timestamps remain 01:19 check-in / 01:22 checkout in Asia/Karachi. Approved revision changes effective attendance to 01:19–01:29, exactly 10 minutes, with reason/decision retained. This is synthetic attendance, not payroll.
- SAMPLE Employee Two has a single 21 December 09:00–17:00 schedule and approved Other leave for that date. Monthly report shows one scheduled day, 480 planned minutes, one leave day, zero worked minutes for that employee. Combined report has 10 confirmed minutes, zero open/unresolved rows, zero absences and no duplicate hours.
- No real supplier payment, refund, customer debt or employee leave was represented by these labeled synthetic records. Business records remain retained and affect reports.

## Current checks

- 59 unit tests pass; TypeScript check and production build are required for the accompanying guidance fixes.
- All 24 migrations apply to a fresh disposable loopback PostgreSQL runtime. All 21 rollback-only SQL suites and the full competing-connection race suite pass. No production database fixtures or auth bypasses are introduced.
- Live `check-access.mjs` passes authentication/origin denial and protected workspace redirect.
- Real browser CSV downloads were independently parsed: sales 4 RECORD rows, net PKR 3,500 and net COGS PKR 2,050; Okara inventory 2 rows / 27 units / PKR 19,390; expenses 3 rows / net PKR 75; settled balances 1 row / net paid PKR 500 / outstanding zero. Each unified CSV contains one separate SUMMARY row. Monthly attendance has exactly 2 rows, 10 worked minutes and 1 leave day.
- Complete printable sales view shows all four source records and matching totals. Physical print output has not been tested.
- No captured console errors/warnings in the live acceptance tab. Copy fixes remove obsolete statements that reports/corrections are upcoming and replace raw credit-selection keys with readable labels.

## Remaining launch gates outside these journeys

Domain/SMTP, daily off-site production backup scheduling and production recovery drill, verified alert delivery, sustained authenticated production-load acceptance, legal/privacy/retention/costing/tax review, approved commercial terms and the PRD's real five-shop/two-week pilot remain open. Backups and SMTP retain the operator's prior deferrals. Passing synthetic or single-owner checks does not close these gates.
