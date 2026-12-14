# POS-02 returns & customer credit

Open a saved invoice from Checkout & invoices. Its reconciliation panel shows original value, returned value, net invoice, net paid after refunds and outstanding balance. Assigned managers/owners can preview and save a linked return or record a subsequent credit payment. Customers & credit provides branch-scoped customer search, balances and invoice drill-down.

## Customers and credit checkout

Create a customer with a name, branch-unique reference and audit reason. Customer records are immutable, so existing invoices retain their identities. Owners and assigned managers may create customers, finalize credit sales and collect later payments. Cashiers retain authorized branch invoice access, but cannot create credit sales, return goods, collect credit payments or browse customer aggregate balances. Employees, unassigned branches, other tenants and anonymous clients are denied. No separate salary/cost/profit access is opened.

Select Customer credit in checkout, choose an existing customer, enter a credit reason and an initial payment (zero for none). Customer search/pagination handles more than the first 20 records. Discounts retain POS-01 permissions and exact allocation. Invoice, initial payment if any, original cost snapshot and stock deduction commit together. The original checkout retry format remains compatible for uncertain requests submitted before migration 0016.

A deposit cannot exceed invoice total. Later payments must be positive and cannot exceed current outstanding. Each has an actor, reason, method, reference and timestamp. A nonblank payment reference cannot be reused for the same invoice/method, including an initial deposit reference. Stable request UUIDs prevent duplicate posting after uncertain responses. Payments are recorded after external receipt of funds; Retalivo does not initiate or verify bank/card transfers.

## Linked returns and stock disposition

Choose sold invoice lines and count returned units as restock, damaged or discarded. Their total cannot exceed the original sold quantity less all prior returns. Preview calculates the retained net sale value, applies it to unpaid outstanding first, and quotes any actual refund for the paid portion. Select cash/card/bank only when a refund is due; otherwise method is none. An invoice payment or other return that changes the quoted split forces a fresh quote before posting.

Returns are restricted to the original invoice branch. Restocked goods add sellable on-hand stock at their original retained cost; inactive catalog status is not a reason to discard returned physical goods, but inactive goods remain unavailable for new checkout until reactivated. Damaged/discarded goods never enter sellable stock. Their original cost is retained as a separate write-off portion. This is a disposition record, not a quarantine-location or insurance workflow.

For each sold line, returned value is the difference between rounded cumulative returned shares of that line's original net amount (after its allocated discount). Original cost is allocated by the same cumulative half-up paisa rule. This ensures all partial returns together reverse exactly the original value and cost. Within a return, the restock share receives rounded proportional original cost; the exact remainder is retained as non-restock write-off. Catalog changes and current branch averages never reprice a linked return. Estimated provenance follows original costs, while private cost tables/helpers remain inaccessible to clients.

The return document/lines, refund record, credit reduction, retained costs, stock/valuation posting and audit entry commit atomically. A failed line, exceeded quantity, stale quote or invalid branch/subscription rolls everything back. Organization serialization also guards simultaneous returns, collections, checkouts and stock changes. New writes require active organization, subscription and branch; expired/suspended/archived history remains readable. New returns/customers are limited to 30 per actor/org/minute and collections to 60.

## Reconciliation, history and recovery

`net invoice = original invoice − returned value`.
`net paid = initial payment + subsequent payments − recorded refunds`.
`outstanding = net invoice − net paid`.

The database checks nonnegative paid/outstanding and prevents excess collection. A credit return can therefore reduce debt, refund money or do both, without creating a negative customer balance. There is no store-credit wallet, interest, automated credit scoring, cross-invoice payment allocation or gateway refund execution in P0.

Invoices, payments, returns, customers and cost snapshots are append-only. No direct balance edits or silent record deletion are available. Payment/return data-entry reversals require a separately audited correction workflow; do not invent a compensating payment or repeat an external refund. Invoice activity, customers and customer invoices use 20-row pagination. Posted reasons, actors, methods, references and dispositions remain visible under branch permissions. Costs remain owner-only/private.

Uncertain writes retain the original body/UUID in session storage scoped to user/org/branch or invoice. Retry that exact action before recording another payment/refund; auth/network failures do not discard the reference. This is tab/session recovery, not offline/cross-device processing. Printing remains separate from posting. Legacy invoices without verified payment history are explicitly excluded from returns/collections and show no asserted outstanding balance in the UI.

## Validation

- Production build/type checking and 39 unit tests passed, including return disposition limits, strict request fields, refund-method consistency, required credit customer/reason and bounded deposits/payments.
- All fourteen rollback SQL suites passed on disposable PostgreSQL. POS-02 verifies partial/full return ceilings, cumulative price/cost rounding, exact original-cost restocking, damaged/discarded exclusion, zero deposit, debt reduction before refund, collections, reference/request deduplication, customer reconciliation, immutable events, cost privacy, lifecycle/role/branch/tenant denial and pre-migration checkout retry compatibility.
- Competing connections verified identical return/payment retry, different returns exceeding remaining sold units, concurrent overpayment and a collection changing a previously quoted refund split. Earlier inventory and checkout races still pass.
- Synthetic desktop/360px UI reviewed for quantity guards, receipt balances, credit mode/customer selection, deposit/outstanding display, role restrictions and no page overflow. Temporary preview route removed before release.
- Local API auth/origin checks passed. Connected Supabase preflight and final deployed acceptance run during release with fixtures rolled back.

Real activated-account return/refund/credit collection and physical printer acceptance remain pilot checks. No real money, customer credentials or operational stock are created by test fixtures. Returns/credit policies and accounting treatment still need pilot/adviser validation. SMTP remains deferred.
