# LIVE NET staging verification checklist

Run these checks against a **disposable staging project** after applying migrations 001–025 in order. Do not use production data for first-pass tests.

## Identity and roles
- [ ] First authenticated user can bootstrap exactly one network.
- [ ] Bootstrap creates the main cashbox and maintenance fund in the selected network currency.
- [ ] A second sign-up remains pending until approved by a network admin.
- [ ] Admin can approve the user as operator or viewer; a second network membership is rejected.
- [ ] Operator can list and review pending store orders, but cannot post financial entries or administer stores.
- [ ] Viewer can read network order summaries but cannot approve/reject.
- [ ] Deactivated users lose network access; admin cannot deactivate or demote their own account.
- [ ] A pending store applicant is not shown in the general pending-user approval list.

## Store onboarding and orders
- [ ] Store application creates a pending application only for the signed-in user.
- [ ] Admin approval creates the store and owner membership in the same network.
- [ ] Rejection requires a reason.
- [ ] Replaying the same order client request ID and identical payload returns the original order.
- [ ] Replaying an order ID with different payload is rejected.
- [ ] Background sync retries after network loss without creating duplicate orders.

## Cards and receipts
- [ ] Card products are visible to authorized network and store users only.
- [ ] Delivery reduces batch stock and increases exactly one store inventory balance.
- [ ] Replaying a delivery client ID returns the original movement; altered payload is rejected.
- [ ] Store sale reduces available stock and writes one sale plus one movement.
- [ ] Replaying a sale client ID returns the original sale; altered payload is rejected.
- [ ] Store user cannot sell more cards than available stock.
- [ ] Cash receipt can be submitted without a transfer reference; bank receipt requires one.
- [ ] Replaying the same receipt number and payload returns the original receipt; conflicting data is rejected.
- [ ] Admin confirmation requires an active same-currency non-personal account and creates one income entry.
- [ ] Rejection requires a reason and does not create an income entry.

## Finance
- [ ] Financial accounts are visible only to network admins.
- [ ] Personal account creation requires a network-member owner.
- [ ] Personal accounts accept personal contributions/withdrawals only; network accounts reject those entry types.
- [ ] Opening balance can be posted once per account only.
- [ ] Replaying a financial client entry ID with the same payload returns the original entry; different payload is rejected.
- [ ] Internal transfer writes balanced debit/credit entries atomically.
- [ ] Replaying a client transfer ID returns the original pair; different payload is rejected.
- [ ] Reversal writes a linked opposite entry and preserves the original ledger entry.
- [ ] Maintenance allocation uses the network timezone, income less expenses, and the configured percentage.
- [ ] Repeating an already allocated period is rejected.
- [ ] Allocation fails safely when the main cashbox lacks sufficient funds.
- [ ] Personal accounts are excluded from network profit allocation.

## Security and operational checks
- [ ] RLS is enabled on every new table.
- [ ] Anonymous users cannot execute privileged RPCs.
- [ ] Android package contains no service-role key or database password.
- [ ] Audit log records bootstrap, user role changes, order reviews, financial entries, transfers, allocations, card deliveries and sales.
- [ ] Verify all network IDs, store IDs, account IDs and currency codes remain within the same network.
- [ ] Confirm the Android debug build and artifact correspond to the latest commit before distribution.

A passing Android build verifies compilation only; it does not prove that these database migrations have been applied or that live RLS/RPC behaviour has passed this checklist.
