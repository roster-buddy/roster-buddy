import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roster_buddy/features/roster/roster_history_delete_button.dart';

void main() {
  Future<void> openConfirmation(
    WidgetTester tester, {
    required bool current,
    required VoidCallback onConfirmed,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RosterHistoryDeleteButton(
            isCurrent: current,
            onConfirmed: onConfirmed,
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Delete roster entry'));
    await tester.pumpAndSettle();
    expect(find.text('Delete this roster entry?'), findsOneWidget);
  }

  testWidgets('cancel does not delete an entry', (tester) async {
    var calls = 0;
    await openConfirmation(
      tester,
      current: true,
      onConfirmed: () => calls++,
    );
    expect(find.textContaining('next available entry'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(calls, 0);
  });

  testWidgets('confirm deletes only after a deliberate second tap', (
    tester,
  ) async {
    var calls = 0;
    await openConfirmation(
      tester,
      current: false,
      onConfirmed: () => calls++,
    );
    expect(calls, 0);
    expect(find.textContaining('from your roster history only'), findsOneWidget);
    await tester.tap(find.text('Delete entry'));
    await tester.pumpAndSettle();
    expect(calls, 1);
  });
}
