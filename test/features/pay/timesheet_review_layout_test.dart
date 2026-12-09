import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roster_buddy/features/pay/timesheet_review_layout.dart';

void main() {
  test('notifications hide empty or routine review while pay review stays available', () {
    bool visible({bool only = true, int differences = 0, int awaiting = 0,
      int followUps = 0, bool error = false}) => showTimesheetReview(
      actionsOnly: only, discrepancies: differences, awaiting: awaiting,
      pendingLocal: followUps, hasError: error);
    expect(visible(), isFalse);
    expect(visible(only: false), isTrue);
    expect(visible(differences: 1), isTrue);
    expect(visible(awaiting: 1), isTrue);
    expect(visible(followUps: 1), isTrue);
    expect(visible(error: true), isTrue);
  });

  test('unread or unchecked payroll is never shown as confirmed', () {
    expect(timesheetReviewGroup('Matches Roster Buddy', discrepancy: false, rosterChecked: false), TimesheetReviewGroup.awaiting);
    expect(timesheetReviewGroup('Overtime code unclear — check original', discrepancy: false, rosterChecked: true), TimesheetReviewGroup.awaiting);
    expect(timesheetReviewGroup('Matches Roster Buddy', discrepancy: false, rosterChecked: true), TimesheetReviewGroup.resolved);
    expect(timesheetReviewGroup('Updated immediately — matches timesheet', discrepancy: false, rosterChecked: true), TimesheetReviewGroup.resolved);
    expect(timesheetReviewGroup('Worked times updated — booking or pay difference remains', discrepancy: true, rosterChecked: true), TimesheetReviewGroup.action);
  });

  testWidgets('compact card keeps correction visible and expands full details', (tester) async {
    var updates = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: TimesheetReviewCard(
      date: DateTime(2026, 11, 20),
      status: 'Book-on differs',
      group: TimesheetReviewGroup.action,
      comparisons: const [(label: 'Timesheet', value: '13:16'), (label: 'Roster Buddy', value: '13:17')],
      details: const [Text('Original roster booking')],
      updateLabel: 'Update Roster Buddy',
      onUpdate: () => updates++,
    ))));
    expect(find.text('13:16'), findsOneWidget);
    expect(find.text('Original roster booking'), findsNothing);
    await tester.tap(find.byType(Checkbox));
    expect(updates, 1);
    await tester.tap(find.text('Full shift details'));
    await tester.pumpAndSettle();
    expect(find.text('Original roster booking'), findsOneWidget);
  });

  testWidgets('awaiting section starts collapsed', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: TimesheetReviewSection(
      group: TimesheetReviewGroup.awaiting, title: 'Awaiting payroll confirmation',
      count: 1, emptyMessage: 'Empty', children: [Text('Pending shift')],
    ))));
    expect(find.text('Pending shift'), findsNothing);
    await tester.tap(find.text('Awaiting payroll confirmation'));
    await tester.pumpAndSettle();
    expect(find.text('Pending shift'), findsOneWidget);
  });
}
