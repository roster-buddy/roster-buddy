import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roster_buddy/core/models/duty.dart';
import 'package:roster_buddy/core/models/duty_type.dart';
import 'package:roster_buddy/core/models/roster_source.dart';
import 'package:roster_buddy/features/authentication/home_screen.dart';

void main() {
  testWidgets('deleting multiple entries keeps history open and refreshes current', (tester) async {
    final date = DateTime(2026, 12, 17);
    Duty entry(String key, String turn, RosterSource source) => Duty(
      date: date, source: source, dutyType: DutyType.working,
      turnNumber: turn, bookOn: '16:05', bookOff: '00:56', historyKey: key,
    );
    final rows = [
      entry('48', '214', RosterSource.fortyEightHour),
      entry('7', '215', RosterSource.sevenDay),
      entry('base', '216', RosterSource.baseRoster),
    ];
    var notifications = 0;
    var loads = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: RosterHistorySection(
      loadHistory: () async {
        loads++;
        return (duties: [...rows], current: rows.firstOrNull);
      },
      hideEntry: (duty) async { rows.remove(duty); },
      onChanged: () => notifications++,
    ))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Roster\nHistory'));
    await tester.pumpAndSettle();
    expect(find.text('Roster history'), findsOneWidget);
    expect(find.byTooltip('Delete roster entry'), findsNWidgets(3));

    await tester.tap(find.byTooltip('Delete roster entry').at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete entry'));
    await tester.pumpAndSettle();
    expect(find.text('Roster history'), findsOneWidget);
    expect(find.byTooltip('Delete roster entry'), findsNWidgets(2));
    expect(find.textContaining('Turn 215'), findsNothing);
    expect(find.text('Current'), findsOneWidget);
    expect(notifications, 0);

    await tester.tap(find.byTooltip('Delete roster entry').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete entry'));
    await tester.pumpAndSettle();
    expect(find.text('Roster history'), findsOneWidget);
    expect(find.byTooltip('Delete roster entry'), findsOneWidget);
    expect(find.textContaining('Turn 216'), findsOneWidget);
    expect(find.textContaining('Turn 214'), findsNothing);
    expect(find.text('Current'), findsOneWidget);

    await tester.tap(find.byTooltip('Delete roster entry'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete entry'));
    await tester.pumpAndSettle();
    expect(find.text('No roster history available for this date.'), findsOneWidget);
    expect(notifications, 0);
    expect(loads, 4);
    await tester.tap(find.byTooltip('Close roster history'));
    await tester.pumpAndSettle();
    expect(notifications, 1);
  });
}
