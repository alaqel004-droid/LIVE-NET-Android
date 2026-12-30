# LIVE NET — Fresh Database Blueprint

## Reset boundary
This design is a new implementation. It does not import, replay, depend on, or modify the legacy migration file `supabase/ALL_MIGRATIONS.sql`. The old schema is treated as out of scope.

## Product scope
LIVE NET is a network operations and accounting application with Arabic RTL user interfaces and direct, automatic cloud synchronization.

## Identity and access
- Supabase Auth is the sole authentication identity source.
- A new `profiles` table stores application profile fields keyed to `auth.users.id`.
- Network access is represented by explicit memberships and roles; no legacy `user_profiles` dependency.
- Account confirmation must not require a network profile to exist before the auth user is created.
- First network administrator setup is an explicit, secure bootstrap flow; never grant admin rights merely because a user signs up.

## Core business domains
1. Networks: network identity, name, currency, lifecycle, and settings.
2. Users and access: profiles, network memberships, role permissions, invitations / join requests.
3. Stores and inventory: stores, store access, opening balances, stock receipts, withdrawals, adjustments, and movement history.
4. Products and sales: card products, batches, sales, returns / reversals, payment status, and idempotency keys.
5. Finance: independent financial accounts, immutable journal entries, transfers, personal-account contributions and withdrawals, and reconciliation.
6. Maintenance and development fund: a separate account with configurable allocation rules; profit-sharing percentages between personal accounts remain unset until explicitly configured.
7. Devices and synchronization: registered devices, sync cursors / events, conflict-safe idempotent writes, and connectivity status.
8. Audit and reporting: append-only audit events and database views / RPCs for dashboard summaries.

## Accounting invariants
- Posted financial entries are immutable; corrections use linked reversal entries.
- Every monetary amount carries the network currency and is validated against it.
- Transfers are represented by balanced debit / credit records and cannot be applied twice.
- The maintenance / development fund is a distinct account. Its allocation percentage is configurable.
- No default equal split or assumed percentage is created for the two personal accounts.
- Inventory is derived from recorded movements; opening balances are explicit dated movements.
- Every operation that may be retried by a mobile client has a unique idempotency key.

## Security and data integrity
- Row Level Security is enabled on every user-facing table.
- Policies scope reads and writes to verified network membership and role.
- Sensitive balance changes happen through narrowly scoped database functions, not unrestricted client updates.
- Authenticated users cannot self-assign elevated roles.
- Audit records are append-only for application roles.
- Database functions use a fixed safe search_path and explicit authorization checks.

## Implementation sequence
1. Fresh core schema and identity bootstrap.
2. Network creation, membership, roles, and store access.
3. Inventory ledger and stock workflows.
4. Products, card inventory, sales, and payments.
5. Financial ledger, personal accounts, transfers, and maintenance allocation.
6. Direct synchronization, idempotency, audit, and reporting.
7. Controlled management, settings, audit, membership and store-order RPCs.
8. Store-level card inventory, delivery and sales.
9. Store payment receipts with review and balanced ledger posting.
10. Realtime publication and foreground Android subscriptions.
11. Integration tests and staged deployment.

## Deployment rule
No SQL is considered deployed until it has been reviewed, executed against the intended empty project, and verified with schema and policy checks. The existing Supabase project must be inspected before any destructive or state-changing action. Never request or expose a service-role secret in chat.
