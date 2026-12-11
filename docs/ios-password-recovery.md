# iPhone password recovery setup

The iPhone app uses the same password reset screen and Supabase Auth recovery
protocol as the web app. Recovery sessions are held separately from normal login
sessions and are never persisted. Dart filters incoming callbacks by HTTPS
origin, path, marker and Auth action; sign-up and ordinary links do not open
this screen. No custom URL scheme or credential logging is introduced.

The built-in Safari fallback keeps working until all signed-link prerequisites
are met. Native reset routing is off by default. Do not enable it in the release
workflow until the following are ready:

For TestFlight in this draft, use the staging website configured as
`IOS_STAGING_RECOVERY_WEB_URL`. It must serve the same web app pointed at
the staging Supabase project, with its own path and origin-root association.
Use that URL (with a trailing slash), host and path in the steps below in
place of the future production example; build both staging clients with
`ROSTER_PASSWORD_RESET_WEB_URL` set to that page. Add the exact marked URL to
the staging project's allow-list. Do not configure the production site to
handle credentials issued by the staging project.

1. Register the final Apple app ID and enable Associated Domains for it. Include
   `applinks:roster-buddy.github.io` in the signed iOS target's
   `com.apple.developer.associated-domains` entitlement; retain any APNs
   entitlements configured for that build. Refresh the signing profile if needed.
2. Publish `apple-app-site-association` (with no extension) at
   `https://roster-buddy.github.io/.well-known/apple-app-site-association`.
   This is the **origin** root and not inside the `/roster-buddy/` project
   website. At this writing the origin root and AASA path both return 404; the
   GitHub Pages owner must enable an owner Pages site (or set up a controlled
   HTTPS domain and update the Dart URL and entitlement to match). Serve
   `application/json` with HTTP 200 and no redirection. Use the final Apple
   application identifier, as shown in the signed entitlement, instead of
   the placeholder below. Ordinary web and email-confirmation URLs must
   remain browser links.

   ```json
   {
     "applinks": {
       "details": [
         {
           "appIDs": ["APP_ID_PREFIX.FINAL_BUNDLE_ID"],
           "components": [
             {"/": "/roster-buddy/", "?": {"source": "ios-recovery"}}
           ]
         }
       ]
     }
   }
   ```

3. Add the exact URL
   `https://roster-buddy.github.io/roster-buddy/?source=ios-recovery`
   to Supabase Auth's redirect allow-list. Keep the existing web reset and
   sign-up URLs. Check that the recovery email template follows its Supabase
   confirmation URL and preserves the redirect. Do not change production
   template behavior speculatively.
4. Add `--dart-define=IOS_PASSWORD_RECOVERY_ENABLED=true` to the signed
   iPhone build only after the domain, entitlement, and allow-list are
   ready. Do not use a plain custom URI scheme as a workaround.
5. Once the signed build is on a physical iPhone, request a reset with a
   test account and use the real email link with the app closed and again
   while already open. Check that the reset screen opens once, accepts a
   new password, and allows signing in. Check an expired link, a web reset,
   an ordinary website link, and the installed/not-installed browser
   fallback. Different email clients and browsers can treat HTTP redirects
   differently, so check the supported mail clients before calling this
   verified. If the redirect remains in Safari, the user's reset must
   still work in Safari with no token copied into a custom app link.

References: [Apple Associated Domains](https://developer.apple.com/documentation/xcode/supporting-associated-domains),
[Apple Universal Link debugging](https://developer.apple.com/documentation/technotes/tn3155-debugging-universal-links),
and [Supabase redirect URLs](https://supabase.com/docs/guides/auth/redirect-urls).
