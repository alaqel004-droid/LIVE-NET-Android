# LIVE NET — Fresh database installation

This folder contains a clean, independent schema for LIVE NET.

## Recommended installation

Use **INSTALL_ALL.sql** for a single ordered installation. It contains migrations 001–012 in sequence, each enclosed in its own transaction.

- [Open consolidated installation SQL](https://github.com/alaqel004-droid/LIVE-NET-Android/blob/main/supabase/fresh_start/INSTALL_ALL.sql)
- [Read the database blueprint](https://github.com/alaqel004-droid/LIVE-NET-Android/blob/main/docs/NEW_DATABASE_BLUEPRINT.md)
- [Read the validation plan](https://github.com/alaqel004-droid/LIVE-NET-Android/blob/main/docs/NEW_DATABASE_TEST_PLAN.md)
- [Read current integration status](https://github.com/alaqel004-droid/LIVE-NET-Android/blob/main/docs/INTEGRATION_STATUS.md)
- [Read the read-only schema smoke test](https://github.com/alaqel004-droid/LIVE-NET-Android/blob/main/supabase/fresh_start/tests/001_schema_smoke_test.sql)

## Supabase steps

1. Open the Supabase project intended for the new LIVE NET database.
2. Open SQL Editor and create a new query.
3. Open INSTALL_ALL.sql from this repository, copy its full contents, and paste them into the SQL Editor.
4. Run the script and inspect the result for errors. Do not assume success unless Supabase reports successful execution.
5. In a separate query, run tests/001_schema_smoke_test.sql.
6. Complete the functional tests in NEW_DATABASE_TEST_PLAN.md before using real operational data.

## Important

- These files are authored for a **new, empty** Supabase database. Do not run them against a database containing data that must be preserved.
- This repository commit does not execute SQL in Supabase. Database deployment must be performed in the Supabase SQL Editor.
- Do not expose the service-role key in the Android application or repository.
- Authentication email redirect/deep-link configuration is an application/Supabase Auth setting and is not changed by these database migrations.
- Personal account profit split percentages remain unset until explicitly configured. The maintenance allocation percentage is also unset by default.
- Realtime publication setup is conditional: migration 012 adds the network-scoped business tables to the standard `supabase_realtime` publication when it exists. The Android app now opens a foreground WebSocket subscription and refreshes the active screen when changes arrive. Offline store/order outbox delivery still uses WorkManager as a fallback; verify two-device behavior against the deployed Supabase project before production.
