import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:roster_buddy/features/authentication/password_recovery_links.dart';
import 'package:roster_buddy/features/authentication/password_reset_screen.dart';
import 'package:roster_buddy/main.dart';

void main() {
  test('iOS only accepts the exact dedicated HTTPS recovery callback', () {
    expect(
      isIosPasswordRecoveryLink(
        Uri.parse('$iosPasswordResetRedirect#type=recovery&access_token=test'),
      ),
      isTrue,
    );
    expect(
      isIosPasswordRecoveryLink(
        Uri.parse('$iosPasswordResetRedirect&error_code=otp_expired'),
      ),
      isTrue,
    );
    for (final link in [
      'http://roster-buddy.github.io/roster-buddy/?source=ios-recovery#type=recovery',
      'https://roster-buddy.github.io.evil.invalid/roster-buddy/?source=ios-recovery#type=recovery',
      'https://roster-buddy.github.io:444/roster-buddy/?source=ios-recovery#type=recovery',
      'https://user@roster-buddy.github.io/roster-buddy/?source=ios-recovery#type=recovery',
      'https://roster-buddy.github.io/other/?source=ios-recovery#type=recovery',
      '$webPasswordResetRedirect#type=recovery',
      '$iosPasswordResetRedirect&source=ios-recovery#type=recovery',
      '$iosPasswordResetRedirect&access_token=test#type=recovery',
      '$iosPasswordResetRedirect&refresh_token=test#type=recovery',
      '$iosPasswordResetRedirect#type=signup',
      '$iosPasswordResetRedirect#type=magiclink',
      '$iosPasswordResetRedirect#type=invite',
      iosPasswordResetRedirect,
    ]) {
      expect(isIosPasswordRecoveryLink(Uri.parse(link)), isFalse, reason: link);
    }
  });

  test('the existing web callback remains valid without a native marker', () {
    expect(
      isPasswordRecoveryCallback(
        Uri.parse('$webPasswordResetRedirect#type=recovery&access_token=test'),
      ),
      isTrue,
    );
    expect(
      isPasswordRecoveryCallback(
        Uri.parse('$webPasswordResetRedirect#type=signup'),
      ),
      isFalse,
    );
  });

  testWidgets('ignores the duplicate cold link but handles a newer warm link', (
    tester,
  ) async {
    final links = StreamController<Uri>();
    addTearDown(links.close);
    final first = Uri.parse(
      '$iosPasswordResetRedirect#error_code=otp_expired&error_description=first',
    );
    final second = Uri.parse(
      '$iosPasswordResetRedirect#error_code=otp_expired&error_description=second',
    );
    await tester.pumpWidget(
      RosterBuddyApp(recoveryLink: first, recoveryLinks: links.stream),
    );
    await tester.pumpAndSettle();
    expect(
      find.byType(PasswordResetScreen, skipOffstage: false),
      findsOneWidget,
    );

    links.add(first);
    await tester.pumpAndSettle();
    expect(
      find.byType(PasswordResetScreen, skipOffstage: false),
      findsOneWidget,
    );

    links.add(second);
    await tester.pumpAndSettle();
    final screen = tester.widget<PasswordResetScreen>(
      find.byType(PasswordResetScreen),
    );
    expect(screen.recoveryLink, second);
    expect(find.text('Reset password'), findsOneWidget);
  });
}
