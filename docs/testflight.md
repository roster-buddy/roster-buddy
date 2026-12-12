# Roster Buddy iPhone beta (TestFlight)

The existing web deployment and unsigned iPhone check are unchanged. The
TestFlight workflow has no push or pull-request trigger. GitHub requires a
manual workflow to be on the default branch before it can be dispatched.
Merging this draft will trigger the **existing** web check/deploy on main,
even though neither the web app nor its workflow changes.

## One-time setup

1. Confirm an active [Apple Developer Program membership](https://developer.apple.com/help/account/membership/program-enrollment/).
   Before enrolling, decide whose name should appear on a future App Store
   listing. Individual membership uses your legal name; an eligible organization
   can enrol under its legal entity name.
2. Pick a permanent reverse-DNS bundle ID under a namespace you control.
   For this parity build, enable **Push Notifications** and **Associated
   Domains** on its Apple App ID before creating the distribution profile.
   Register an [explicit App ID](https://developer.apple.com/help/account/identifiers/register-an-app-id/)
   and [create the iOS app record](https://developer.apple.com/help/app-store-connect/create-an-app-record/add-a-new-app/)
   with exactly that ID in App Store Connect. Do not register
   `com.example.rosterBuddy`; it is the placeholder in the unsigned build.
   The workflow only replaces it in the temporary Runner Release build.
3. Set up an **Apple Distribution** signing identity as a password-protected
   P12, and an [App Store Connect provisioning profile](https://developer.apple.com/help/account/provisioning-profiles/create-an-app-store-provisioning-profile/)
   for that exact app ID and certificate. If you don't have a Mac, a trusted
   terminal such as a private Codespace can generate a private key and CSR
   with OpenSSL; upload only the CSR to Apple's Certificates portal. Use the
   returned certificate and the same private key to export the P12. If
   generating with OpenSSL 3, use its `pkcs12 -export -legacy` option for
   compatibility with macOS Keychain import. Never commit any of these files.
4. Create a [team App Store Connect API key](https://developer.apple.com/documentation/appstoreconnectapi/creating-api-keys-for-app-store-connect-api)
   with a role allowed to upload builds. Use the lowest sufficient role (Developer
   can upload builds); save the downloaded P8 and note its key ID and issuer ID.
5. In GitHub, go to **Settings → Environments → New environment → testflight**.
   Under deployment branches, allow only the branch **main** (no tags).
   Add the following as **environment** values, not repo-wide values:

   | Kind | Name | Value |
   | --- | --- | --- |
   | Variable | `APPLE_TEAM_ID` | Apple’s 10-character Team ID |
   | Variable | `IOS_BUNDLE_ID` | Registered app bundle ID |
   | Variable | `IOS_STAGING_SUPABASE_URL` | Isolated Supabase project HTTPS URL |
   | Variable | `IOS_STAGING_SUPABASE_PUBLISHABLE_KEY` | Publishable key from that test project, never a service key |
   | Variable | `IOS_STAGING_RECOVERY_WEB_URL` | Isolated HTTPS web app URL, including its trailing slash |
   | Secret | `IOS_DISTRIBUTION_P12_BASE64` | Base64 of the Apple Distribution P12 |
   | Secret | `IOS_DISTRIBUTION_P12_PASSWORD` | Password for the P12 |
   | Secret | `IOS_PROVISION_PROFILE_BASE64` | Base64 of the App Store Connect profile |
   | Secret | `ASC_API_KEY_ID` | App Store Connect API key ID |
   | Secret | `ASC_API_ISSUER_ID` | App Store Connect issuer ID |
   | Secret | `ASC_API_PRIVATE_KEY_BASE64` | Base64 of the downloaded P8 |

   Encode a file on a trusted machine with
   `python3 -c 'import base64, pathlib, sys; print(base64.b64encode(pathlib.Path(sys.argv[1]).read_bytes()).decode())' /path/to/file`.
   Base64 is not encryption. Paste the output directly into the GitHub secret,
   not into GitHub issues, source files, terminal transcripts you share, or chat.
   Store the originals securely and remove temporary copies. Consider requiring
   approval in the environment if there is a second trusted maintainer.

## First-beta parity with the live web app

The [published web build](https://roster-buddy.github.io/roster-buddy/) reported
revision [`b0f971f`](https://github.com/roster-buddy/roster-buddy/commit/b0f971f3f0e255726f32e1facc855a3eb00efe95)
on 11 December 2026. Compare against the currently published revision if it
advances, and record the web and iOS revisions with the results. Keep the same
in-app screens, words, layouts, defaults, decisions and outcomes. The system
camera, file picker and permission prompts can be iOS controls, but must cover
the same tasks and must not remove options. A successful build is not a parity test.

**Known differences and candidate fixes (device verification outstanding):**

- iPhone code uses the same bundled browser engine for OCR recovery and Base
  Roster grids, searchable job-card PDFs, and job-card rendering. The shared
  secure OCR first pass is unchanged. Confirm the iPhone reads the same rows
  and catches the same uncertainty; check large photos and native HEIC too.
- iPhone device notification controls and tap routing use Apple Push
  Notifications. Lock-screen alerts deliberately omit duty, leave and pay
  details so a device that signed out offline cannot display private details.
  Open the same date or notification details in the app.
- Native password recovery shares the web reset screen. App links require the
  signed Associated Domains entitlement, a configured HTTPS association,
  and the exact auth redirect URL. Safari fallback remains.
- Both platforms show the same payslip PDF action. The iPhone opens the
  document in the app rather than a new Safari tab. The iPhone note editor
  follows the Safari controls and preserves spaces and line breaks. System
  Files, Photos, and permission prompts should be compared on a device.

Before signing off for the first TestFlight upload, verify the pre-upload
checks and confirm the isolated staging services are ready. Use the same anonymised fixtures on both sides:
Base Roster photos and multipage PDFs; 10-day, 7-day and 48-hour amendments;
original job-card PDFs; and timesheets. Compare imported line/turn/book-on and
book-off times, valid dates, flagged rows, and manual correction results. Include
the full Base Roster grid and the partly unreadable 48-hour row regression.
Check upload capture/import, Home and Calendar (light/dark and long notes),
roster history and priority, leave/RDW actions, pay and notifications against
the live web behaviour. Pay checks include a shorter 8:20 allocation worked
for 9:00 yielding 40 minutes and a longer allocation using the 8:45 Spare
threshold. Compare shared roster publication using two test accounts, not
production roster changes. Do not commit staff documents or payroll records.

Run the unsigned build and regression checks before upload; leave
`web_parity_checked` off while any known gap is open. After Apple processes the
first candidate, repeat the checklist on a physical iPhone before calling
parity verified or inviting other drivers. Offline and reconnect behaviour
is separate work and must not remove or alter existing online behaviour.

## Device services before a signed build

- Follow [iPhone password recovery setup](ios-password-recovery.md). The
  host-root association file and the Supabase redirect allow-list must be
  configured on staging before turning native recovery on. An unsigned compile does not need
  these services. Verify recovery across a real test email before release.
- Follow the [native push setup](native_push.md) for an authorized test backend and Apple
  production APNs credentials for TestFlight. Keep the existing web push
  keys and service intact. Do not copy Apple keys to an app, repo or chat.

## First run from iPad

1. Once the workflow is on main, open **Actions → Roster Buddy iOS TestFlight
   → Run workflow**. Use **verify** first. It builds an unsigned iPhone version
   and does not use Apple credentials or upload anything.
2. After completing the pre-upload parity checks, choose **main**, tick
   **web_parity_checked**, and use **upload**. Only that mode uses the
   secured environment, signs, and submits the IPA to App Store Connect.
   It uses the isolated test backend and recovery site, not live roster data.
   If App Store Connect already has a build for this marketing version,
   check that its build number is lower than the workflow's run number and
   attempt, or bump the app version before uploading.
3. Check **App Store Connect → Roster Buddy → TestFlight** for processing,
   export-compliance questions, and build availability. Add yourself as
   an internal tester and install the build through TestFlight. Uploading the
   binary doesn't publish it to the App Store or invite other drivers.
4. This beta only makes the current app installable. Prove offline reading and
   shared amendments separately with synthetic test data before inviting colleagues.
