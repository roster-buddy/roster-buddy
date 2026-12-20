import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';

const webPasswordResetRedirect = String.fromEnvironment(
  'ROSTER_PASSWORD_RESET_WEB_URL',
  defaultValue: 'https://roster-buddy.github.io/roster-buddy/',
);
const iosPasswordResetRedirect =
    '$webPasswordResetRedirect?source=ios-recovery';

/// This is enabled only after the website association, signed entitlement and
/// Supabase redirect allow-list are all in place. Otherwise Safari still works.
const _iosPasswordRecoveryEnabled = bool.fromEnvironment(
  'IOS_PASSWORD_RECOVERY_ENABLED',
);

bool get usesIosPasswordRecoveryLinks =>
    _iosPasswordRecoveryEnabled &&
    !kIsWeb &&
    defaultTargetPlatform == TargetPlatform.iOS;

String get passwordResetRedirect => usesIosPasswordRecoveryLinks
    ? iosPasswordResetRedirect
    : webPasswordResetRedirect;

/// Only consume a recovery callback, not sign-up, invitation or magic links.
/// Recovery credentials live in the fragment rather than in a server-visible
/// query string; Supabase can return expired-link errors in the query instead.
bool isPasswordRecoveryCallback(Uri uri) {
  try {
    final fragment = Uri.splitQueryString(uri.fragment);
    return fragment['type'] == 'recovery' ||
        fragment['error_code'] == 'otp_expired' ||
        uri.queryParameters['error_code'] == 'otp_expired';
  } on FormatException {
    return false;
  } on ArgumentError {
    return false;
  }
}

bool isIosPasswordRecoveryLink(Uri uri) {
  final target = Uri.parse(iosPasswordResetRedirect);
  if (uri.scheme != target.scheme ||
      uri.host != target.host ||
      uri.port != target.port ||
      uri.userInfo.isNotEmpty ||
      uri.path != target.path) {
    return false;
  }
  try {
    final query = uri.queryParametersAll;
    final source = query['source'];
    return source != null &&
        source.length == 1 &&
        source.single == 'ios-recovery' &&
        !query.containsKey('access_token') &&
        !query.containsKey('refresh_token') &&
        isPasswordRecoveryCallback(uri);
  } on FormatException {
    return false;
  } on ArgumentError {
    return false;
  }
}

Future<Uri?> readInitialIosPasswordRecoveryLink() async {
  if (!usesIosPasswordRecoveryLinks) return null;
  try {
    final link = await AppLinks().getInitialLink();
    return link != null && isIosPasswordRecoveryLink(link) ? link : null;
  } catch (_) {
    // A platform error should not block launch or print any raw callback.
    return null;
  }
}

Stream<Uri>? get incomingIosPasswordRecoveryLinks =>
    usesIosPasswordRecoveryLinks
    ? AppLinks().uriLinkStream.where(isIosPasswordRecoveryLink)
    : null;
