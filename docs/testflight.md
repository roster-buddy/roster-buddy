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

## First run from iPad

1. Once the workflow is on main, open **Actions → Roster Buddy iOS TestFlight
   → Run workflow**. Use **verify** first. It builds an unsigned iPhone version
   and does not use Apple credentials or upload anything.
2. When ready, choose **main** and use **upload**. Only that mode uses the
   secured environment, signs, and submits the IPA to App Store Connect.
   If App Store Connect already has a build for this marketing version,
   check that its build number is lower than the workflow's run number and
   attempt, or bump the app version before uploading.
3. Check **App Store Connect → Roster Buddy → TestFlight** for processing,
   export-compliance questions, and build availability. Add yourself as
   an internal tester and install the build through TestFlight. Uploading the
   binary doesn't publish it to the App Store or invite other drivers.
4. This beta only makes the current app installable. Prove offline reading and
   shared amendments separately with synthetic test data before inviting colleagues.
