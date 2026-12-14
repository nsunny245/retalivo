# POS-01 checkout

Open Checkout & invoices, choose a branch, then scan/type a SKU or barcode and press Enter. Exact-code lookup adds a single unambiguous active variant. A code matching another variant's SKU/barcode requires explicit selection; product search supports names/options. Review quantities, payment and optional customer details, then finalize once. The saved receipt can be reopened and reprinted independently of checkout.

## Roles and recorded payments

Owners and assigned managers/cashiers may checkout and read branch invoice history. Employees, other tenants, unassigned branches and anonymous users are denied. Owners/assigned managers may apply an invoice-level PKR discount with a reason; cashiers cannot apply discounts. A cashier needing a discount must ask an authorized person to complete checkout under their own account.

Payment methods are cash, card and bank transfer. Cash tendered must cover the total and exact change is recorded. Card/bank amounts equal the invoice total: staff confirm the external payment and optionally record a terminal/transfer reference. Retalivo does not charge cards, initiate bank transfers, verify external settlement or store card/account credentials. POS-01 records one complete payment, including a zero-total fully discounted invoice. POS-02 additionally supports named-customer credit with an initial deposit and later collections. Split tender in one checkout remains outside P0.

An optional customer name/reference is retained on the invoice, without creating a customer account or credit ledger. POS-02 now supplies linked returns and credit accounts; see docs/RETURNS_CREDIT.md. Tax fields/policies remain PRD decisions: no tax amount or fiscal/tax-invoice certification is inferred. This is a sales receipt, not launch/legal sign-off.

## Transaction integrity and money

Migration 0015 finalizes the immutable invoice/lines, one payment, stock document/movements, retained cost of goods sold and audit event in one transaction. Organization serialization begins before permissions, retry and balance checks. Catalog price/version snapshots must still match the server catalog; changed/inactive items and insufficient stock roll back all writes, including invoice numbering. Active branch, organization and subscription are required for new sales; readable retained history remains available after expiry/archive/suspension.

Monetary values are integer paisa throughout, formatted as PKR with two decimals. Browser arithmetic uses BigInt. Up to 25 distinct variants / 1,000,000 units each are supported, with invoice subtotal/tender capped at PKR 9,999,999,999.99. The discount cannot exceed subtotal. Per-line discount is floor(invoice discount × line gross / subtotal), with the remaining paisa distributed in stable variant-ID order. Line nets sum exactly to the final invoice. No floating-point percentage rounding is used.

New invoice numbers are organization-scoped RT-00000001 sequences allocated transactionally. Finalized invoices/payments/lines cannot be edited/deleted. Prices, labels, customer/payment references and the discount reason remain attached to the receipt. Cost snapshots capture the actual proportional carrying-value deduction and retain estimated provenance, even after full stock depletion. Later catalog or supplier-cost changes cannot reprice old invoices.

Legacy sale-line cost values move into private RLS-protected storage before cashier reads are enabled. Legacy invoices are clearly labeled; original unit-cost totals are preserved and no historical payment or stock event is invented. Owner cost fields are supplied through the receipt RPC; other roles receive no cost/estimate fields and cannot access private tables/functions. The customer printout excludes the owner cost section.

## Network and printer recovery

A sale UUID identifies its complete intent. Exact retries, including reordered lines, return the same result. Changed details/another actor under that UUID are rejected. The browser retains uncertain checkout requests in session storage scoped to user/organization/branch and permits only exact retry until resolved. Auth/network failures keep the original reference. Do not collect payment twice or start the same sale under a new UUID when its result is uncertain. Saved invoices can be found by invoice number, sale ID or customer.

Printing is a separate window.print action on a saved receipt and never calls finalization, refund or stock APIs. Printer cancellation/failure does not reverse the sale; reopen and reprint the same receipt. Physical printer compatibility/print quality must be checked in the pilot. Ordinary cart drafts are not durable/offline; uncertain submitted intents are retained only in that browser tab/session.

## Verification

- Production build/type checking and 35 unit tests passed. Tests cover exact paisa, tender rules, malformed/spoofed items, unsafe totals, duplicate variants and money parsing.
- All thirteen SQL suites passed on disposable PostgreSQL. Checkout tests cover invoice/payment/stock atomicity, reordered retries, discount allocation and role restrictions, cash change/noncash totals, zero-total invoices, multi-item rollback, stale prices, retained costs, estimated full depletion, immutable records, pagination, lifecycle and branch/tenant/anonymous isolation.
- Competing connections verified one complete checkout under identical retry, last-unit contention between different invoices, price change while waiting and cashier grant revocation during the lock wait. Existing count/receipt/transfer concurrency checks still pass.
- Legacy migration verification preserves original costs privately without inventing payment records.
- Synthetic desktop/360px checkout and receipt UI inspected: item selection, 2 × PKR 100.25 = PKR 200.50, PKR 49.50 change from PKR 250, no page overflow, cashier discount restriction and separate reprint control. Temporary preview route removed.
- Local access checks passed. Connected Supabase preflight and deployed migration/access verification are performed during release, with synthetic fixtures rolled back.

Real activated-account checkout/payment-recording, scanner hardware and printer acceptance remain pilot checks. Costing/accounting policy still needs adviser review. SMTP stays deferred. No real payments or passwords are created by regression tests.
