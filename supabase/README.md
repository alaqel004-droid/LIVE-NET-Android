# LIVE NET Supabase setup

This directory contains the schema and server-side workflows for the **new LIVE NET application**.

## Safety rules

- Use a new, empty Supabase project dedicated to LIVE NET.
- Do not apply these migrations to the retired/legacy application database.
- Apply migrations in ascending numeric order, once each, through Supabase CLI or a reviewed migration deployment pipeline.
- Never place a Supabase `service_role` key in the Android application. The app uses the publishable key and the signed-in user's access token.
- Do not manually insert balances or edit/delete financial ledger entries. Use the provided RPC workflows.
- Review the SQL and confirm the target project before applying any migration. The repository files are source-controlled definitions; their presence does not mean they have been applied to a live project.

## Apply the complete schema in Supabase (recommended)

For a fresh LIVE NET Supabase project, use the consolidated script:

1. Open the [LIVE NET Supabase project](https://supabase.com/dashboard/project/birdirqxcoclpzsucofd) and confirm that the project reference is `birdirqxcoclpzsucofd`.
2. Open **SQL Editor** in the Supabase dashboard and create a new query.
3. Open [ALL_MIGRATIONS.sql](./ALL_MIGRATIONS.sql), copy the entire file, and paste it into the SQL Editor.
4. Run the query once. Wait for execution to finish and check that Supabase reports success.
5. In **Table Editor**, confirm that the public schema contains `user_profiles`. The Android sign-in flow requires this table.
6. If the query reports an error, stop and resolve that error before attempting sign-in. Do not run only selected fragments or create the missing table manually.

The consolidated script contains migrations 001–025 in numeric order. **Do not run the individual migration files again after successfully running the consolidated script.** Run this only against the new, empty LIVE NET project. Applying the script in the repository does not apply it to Supabase automatically.

## Migration map

| Migration | Purpose |
|---|---|
| 001 | Core schema, roles, RLS and base security helpers |
| 002 | Store onboarding, order submission and review workflows |
| 003 | Card inventory, store receipts and payment confirmation |
| 004 | Financial transfers, reversals and balance view |
| 005 | Financial reversal integrity |
| 006 | Cross-network relationship integrity |
| 007 | Opening balances and paired transfer reversals |
| 008 | Reversal concurrency protection |
| 009 | Currency consistency |
| 010 | Audited sync-event capture and admin feed |
| 011 | Admin setup RPCs for accounts, card products, batches and settings |
| 012 | Store inventory sync identity |
| 013 | One-time first-network bootstrap; creates the main cashbox and maintenance fund |
| 014 | Secure store creation and archiving RPCs |
| 015 | Idempotent store order submission |
| 016 | Authenticated active-network discovery for store onboarding |
| 017 | Validated, idempotent financial ledger posting |
| 018 | Period-based profit calculation and maintenance-fund allocation |
| 019 | Scoped store-portal read policies for network context and card catalog |
| 020 | Idempotent store payment receipt submission |
| 021 | Idempotent card deliveries and store card sales |
| 022 | Secure network-user approval, role changes and deactivation |
| 023 | Operator order workflows and read-only member access |
| 024 | Idempotent internal financial transfers |
| 025 | Secure aggregated financial dashboard summary |

## Financial behaviour

- The main cashbox and maintenance/development fund are provisioned when the first network is bootstrapped.
- Personal accounts are created separately and assigned to a selected network member. No equal split or personal percentage is assumed.
- Opening balances are one-time immutable ledger entries.
- Financial corrections are posted as reversal entries; original entries remain immutable.
- Maintenance allocation is performed explicitly when an administrator closes a completed date period. The server calculates income less expenses in the network's configured timezone and transfers the configured percentage from the main cashbox to the maintenance fund. It refuses duplicate or overlapping periods and insufficient source balances.
- Store payment receipts remain pending until an administrator confirms them against a same-currency non-personal account. Confirmation creates the linked income ledger entry atomically.

## App integration status

The Android app has client methods and screens for the workflows listed above. Cloud operations require the corresponding migrations to be applied to the intended Supabase project. Background sync is not a substitute for applying schema migrations.
