# LIVE NET — Integration status

## Implemented in the repository

- Fresh Supabase schema split into 12 ordered migrations under `supabase/fresh_start/`.
- `INSTALL_ALL.sql` is regenerated from the numbered migration files; the current consolidated file includes all 12 files in order.
- Android data access has been moved to the fresh schema's tables and RPCs for authentication/profile access, network membership, stores, store access requests, store orders, finance, card batches, store card stock/sales, and store payment submissions.
- Financial posting uses balanced ledger RPCs, immutable entries, opening balances, transfers and reversal entries.
- Foreground Android Realtime WebSocket subscriptions refresh active network screens when published database changes arrive. WorkManager remains as an offline outbox fallback for store/order changes.
- Android devices are registered per network. The app verifies the registered device status at startup and every 30 seconds while active; a revoked device is signed out on the next successful status check.
- Reports and network settings are connected to live Supabase data; the admin device registry supports revocation.
- Operational/financial reads are restricted to owner, admin and operator roles; viewer access remains focused on network-level order visibility.
- Android app version is 1.3.0. Release APKs are signed by the persistent GitHub Actions upload key.

## Not yet verified against the live Supabase project

The repository work does not execute SQL inside Supabase. The following remain deployment/runtime checks:

1. Apply `supabase/fresh_start/INSTALL_ALL.sql` to the intended empty Supabase project.
2. Run `supabase/fresh_start/tests/001_schema_smoke_test.sql` and require a clean pass.
3. Verify the Auth redirect allow-list contains `livenet://auth/callback`.
4. Test sign-up, email confirmation, first-network bootstrap and membership approval on a real Android device.
5. Test two authenticated devices on the same network and confirm realtime updates arrive; confirm users from another network do not receive those changes.
6. Exercise store orders, card delivery/sales, store payment review, finance entries, reversals and offline retry behavior with test data before production.

## Deployment safety

Only apply the installer to a new, empty project whose contents may be initialized. Do not place a service-role key in the Android app or repository. A successful APK build is not proof that the SQL has been deployed or that live database workflows have passed.
