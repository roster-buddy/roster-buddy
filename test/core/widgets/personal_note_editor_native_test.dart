import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roster_buddy/core/widgets/personal_note_editor_native.dart';

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  testWidgets('iPhone notes preserve spaces and line breaks when saved', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    String? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await openPlatformNoteEditor(context, 'Old note');
              },
              child: const Text('Open note'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open note'));
    await tester.pumpAndSettle();
    expect(find.text('Edit plans or note'), findsOneWidget);
    expect(find.text('Old note'), findsOneWidget);
    await tester.enterText(
      find.byType(TextField),
      'Dinner at 19:30\nBring keys',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(result, 'Dinner at 19:30\nBring keys');
  });
}
