# Native iPhone device notifications

Native iOS uses Apple Push Notification service (APNs). Browser/Home Screen
Web Push still uses its existing subscription, VAPID keys, queue, and settings.
Both use the existing authenticated `roster-push` function and delivery tables;
this work adds no migration.

## Staging setup before a device test

1. Enable the **Push Notifications** capability for the explicit iOS bundle ID
   in the Apple developer account, then regenerate the matching signing profile.
   TestFlight must be signed with a profile that grants `aps-environment` of
   `production`. Debug builds use a development profile and APNs sandbox.
   Inspect the signed app's entitlements; an unsigned compile cannot prove this.
2. Obtain the APNs signing key approved for the correct environment/topic.
   This is an **APNs** key, not a TestFlight upload key. On the isolated
   Supabase test environment, set these Edge Function secrets:

   - `APNS_KEY_ID`, `APNS_TEAM_ID`, `APNS_TOPIC` (exact registered bundle ID)
   - `APNS_KEY_P8_BASE64` (base64 of the entire APNs .p8 PEM file)
   - For a sandbox build, the same names with `APNS_SANDBOX_` instead of
     `APNS_`: `APNS_SANDBOX_KEY_ID`, `APNS_SANDBOX_TEAM_ID`,
     `APNS_SANDBOX_TOPIC`, `APNS_SANDBOX_KEY_P8_BASE64`

   Keep the existing dispatch/VAPID configuration in place for the shared
   queue. Never add an Apple private key to Git, the app bundle, or a chat.
3. Deploy the updated `roster-push` function to staging only, retaining the
   existing authentication configuration for the dispatcher. Native requests
   authenticate against Supabase Auth; database operations and routing are
   scoped to the verified account, never a user ID supplied by the app.
   Staging must use test accounts and datasets, not live roster documents.

## Verification

- Run `node --test supabase/functions/roster-push/apns.test.mjs browser-scanner/push.test.mjs`.
  This checks request contents, cryptographic signing, account attribution,
  route validation, and the existing Web Push tests, not actual Apple delivery.
- On a signed iPhone, enable from the same Device notifications settings,
  send a test, then verify another device does not receive it. Verify disabled
  and system-denied settings, re-enable, and check a real staging shift
  reminder opens the relevant date after tapping (app warm and cold).
- Test changing a token and signing into a different account. Signing out
  clears local notification ownership; online it also removes the server
  subscription. If sign-out happens offline, the system may still show a
  generic banner until Apple/session state catches up; it must never reveal
  shift/leave/pay details or open the previous account's date. For the same
  reason, native lock-screen alert text is deliberately generic; the matching
  update details remain available inside the app.
- Re-run the web enable/test/disable flow in a separate test browser and verify
  the scheduler still delivers existing web events. Do not promote the updated
  function or claim parity until staging APNs delivery and these checks pass.
