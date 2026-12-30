# LIVE NET — Fresh Database Test Plan

## Scope and isolation
This plan applies only to the independent SQL files in `supabase/fresh_start/`. It does not use or modify any other schema or migration history. No operational or sample business data is required.

## Application order
Apply the numbered files in this exact order to a new, empty Supabase project:
1. `001_core_foundation.sql`
2. `002_inventory_ledger.sql`
3. `003_financial_ledger.sql`
4. `004_cards_and_sales.sql`
5. `005_device_sync.sql`
6. `006_maintenance_allocation.sql`
7. `007_integrity_and_append_only.sql`
8. `008_management_rpcs.sql`
9. `009_store_operations.sql`
10. `010_card_store_inventory.sql`
11. `011_store_payments.sql`
12. `012_realtime_publication.sql`

Then run `tests/001_schema_smoke_test.sql`. The smoke test is read-only and verifies required tables, RLS enablement, and selected RPC signatures.

## Required functional tests before production
- Sign-up: a newly confirmed Auth user receives exactly one profile row.
- Network bootstrap: creating a network creates its owner membership, settings row, general account, and maintenance/development account in one transaction.
- Access isolation: a user outside a network cannot read its records or call its protected RPCs; viewer/operator/admin roles are tested separately.
- Management RPCs: only administrators can create stores, inventory items, card products, and personal accounts; only owners can assign administrator access; store assignments require active network membership.
- Realtime: connect two authenticated Android sessions to the same network, verify that changes to orders, financial transactions, card stock, stores and payment receipts trigger a fresh read in the other foreground session; verify that another network's events are not delivered.
- Store workflow: request access, approve as operator/viewer, verify store and memberships, submit and review orders, and confirm rejected orders cannot be reviewed twice.
- Card workflow: receive a central batch, deliver part to a store, verify central/store balances, sell from store stock, and confirm insufficient stock is rejected.
- Store payments: submit cash/bank-transfer receipt, reject missing transfer references, confirm with a receiving account, and verify the balanced ledger posting is created once.
- Financial ledger: test cash, bank, maintenance and personal account entries, transfers across asset/liability account types, opening balances, and one-time reversals.
- Settings and audit: maintenance and personal split percentages can be configured without automatic profit splitting; audit events are writable only by authorized network operators/admins and cannot be edited or deleted.
- Stock ledger: opening, receipt, issue, and adjustment movements update balances correctly; negative stock and cross-network references are rejected.
- Financial ledger: balanced postings succeed; unbalanced postings, inactive accounts, and cross-network accounts are rejected; posted records cannot be updated or deleted.
- Cards: batch receipt and sale succeed; insufficient stock rolls back the sale; repeated idempotency keys with changed payloads are rejected; FIFO stock consumption is verified.
- Card payment: receipt amount cannot exceed the unpaid sale amount; each receipt creates a balanced cash/receiving-account debit and income-account credit; repeated requests do not duplicate the receipt or posting.
- Maintenance allocation: unset percentage blocks allocation; configured percentage is applied to the explicitly supplied profit base; personal split percentages remain unset until deliberately configured.
- Device sync: device ownership is enforced, revoked devices cannot publish, cursor reads are ordered, and idempotency-key payload mismatches are rejected.
- Realtime: verify the `sync_events` table appears in the project's Realtime publication and that authenticated clients receive only authorized events.

## Operational safety
- Do not apply these scripts to a project containing data that must be preserved.
- Use a new empty project and a non-production test account first.
- Keep the Supabase service-role key private; never place it in the Android app or repository.
- Validate the SQL against the target Supabase/PostgreSQL version and complete the functional tests above before production use.
- The repository commits are not evidence that SQL has been executed in Supabase. Deployment and runtime verification are separate steps.
