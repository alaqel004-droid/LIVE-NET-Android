# LIVE NET Supabase Auth Setup

Project reference: `birdirqxcoclpzsucofd`

## Dashboard settings required

Open **Authentication → URL Configuration**:
- Keep the project Site URL as the intended web fallback.
- Add `livenet://auth/callback` to **Additional Redirect URLs** exactly.

Open **Authentication → Sign In / Providers → Email**:
- Enable Email provider.
- Enable **Confirm email**.
- Save changes.

Open **Authentication → Settings / Security and Protection**:
- Enable **Leaked Password Protection** (HaveIBeenPwned check).
- Keep password minimum length at least 8 characters.

## Android behavior

- Signup calls `/auth/v1/signup` with `redirect_to=livenet://auth/callback`.
- Confirmation callback accepts access/refresh tokens in the URL fragment and token_hash verification links.
- Sessions are stored encrypted using Android Keystore AES-GCM.
- On app startup, the stored refresh token is exchanged before protected content is shown.
- The app's custom URL scheme is registered in AndroidManifest.xml; MainActivity uses singleTask so callback links return to the existing task.
- Protected screens are rendered only after profile and active membership/role checks.
- Database tables in public use RLS; SECURITY DEFINER RPCs remain callable by authenticated users only and validate the caller identity/role internally.

## Release verification still required

1. Confirm the three Dashboard settings above.
2. Register with a real email address and confirm that the message arrives.
3. Tap the newest confirmation link on the Android device and verify the app opens.
4. Sign in, close/reopen the app, and verify session restoration.
5. Test a signed-out request against a protected table and confirm it is denied.
6. Test a user without active membership and verify no protected network screen opens.

A successful Gradle build does not replace the real-device email and authorization tests.
