# LIVE NET — Integration status

## Verified repository and live Supabase state

- Android package identity remains `com.livenet.app`; the app is configured as version `1.2.1` with a CI-derived version code.
- The active Supabase project is `LIVE-NET-NEW`. Its live schema exposes the network-scoped tables used by the app, and the relevant tables are present in the `supabase_realtime` publication.
- The live financial RPC `live_net_post_account_entry` matches the Android repository call signature. The live function checks authentication, active network membership, role authorization, account status, and valid entry/account combinations.
- The live store/order RPC signatures were checked against the Android repository methods.
- The local SQLite database uses additive upgrades. Version 4 adds network scoping to stores, orders, financial entries, and offline outbox records without dropping existing tables or rows. Cached store lists and local order queries are filtered to the active network; creating an order also verifies that its store belongs to that network.
- Offline store, order, and supported financial-entry writes are queued with their network ID. The worker reads only the active network's queue. Unsupported financial transfer/reversal shapes remain queued rather than being silently discarded.
- Financial entry retry requests use a stable idempotency key. The worker drains the network-scoped outbox in stable chronological pages of 50, advancing past deferred/unsupported rows without deleting them or starving later supported operations.
- Foreground Supabase Realtime subscriptions are limited to the active network and use the server's RLS-protected publication.
- Foreground REST/RPC requests use the latest saved access token only when its authenticated user ID matches the request's session; a token from a different signed-in account is never substituted.

## Automated Android validation

The GitHub Actions workflow `.github/workflows/android-validation.yml` runs:

- `gradle testDebugUnitTest`
- `gradle lintDebug`
- `gradle assembleDebug`

A successful debug validation is not the same as a signed release APK or proof of full device-level behavior.

## Remaining production acceptance checks

1. Test sign-up, email confirmation, session restoration, and first-network bootstrap on a physical Android device.
2. Test two authenticated devices on the same network and verify realtime refreshes; verify another network cannot observe those changes.
3. Exercise store creation, archiving, order submission/review, financial posting, reversals, offline retry, and network switching using test records.
4. Confirm existing local outbox records and cached business rows created before database version 4 are reviewed safely: their network ID is intentionally left unknown unless it can be matched from an authenticated server response; unclassified rows are not shown as belonging to another network or sent under a guessed network.
5. Build and install a signed release APK using the existing persistent signing configuration, confirming that the package identity and signing certificate match the installed app before distribution.

## Deployment safety

- Do not put a service-role key or secret key in the Android app or repository.
- Do not reset or replace the live Supabase project as part of an Android release.
- Do not delete local app data to resolve an upgrade issue.
- Do not merge or distribute a release until automated validation and the remaining device-level acceptance checks are complete.
