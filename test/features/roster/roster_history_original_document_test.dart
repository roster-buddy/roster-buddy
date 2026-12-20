import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roster_buddy/core/models/duty.dart';
import 'package:roster_buddy/core/models/duty_type.dart';
import 'package:roster_buddy/core/models/roster_source.dart';
import 'package:roster_buddy/features/authentication/home_screen.dart';

void main() {
  testWidgets('amendment headings open their exact uploads without reverting', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final date = DateTime(2027, 1, 6);
    Duty sheet(RosterSource source, String row, String doc) => Duty(
      date: date, source: source, dutyType: DutyType.working,
      historyKey: 'sheet:$row:2027-01-06', sourceDocumentId: doc,
      turnNumber: '208', bookOn: '06:10', bookOff: '14:21');
    final current = sheet(RosterSource.fortyEightHour, 'current', '48h-original');
    final first = sheet(RosterSource.sevenDay, 'first', '7d-first');
    final second = sheet(RosterSource.sevenDay, 'second', '7d-second');
    final ten = sheet(RosterSource.tenDay, 'ten', '10d-original');
    final unavailable = Duty(date: date, source: RosterSource.sevenDay,
      dutyType: DutyType.working, historyKey: 'prior:manual:fixture');
    final opened = <String>[];
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: RosterHistorySection(
      loadHistory: () async => (duties: [current, first, second, ten, unavailable], current: current),
      onChanged: () => fail('Opening a document must not change history'),
      hideEntry: (_) async => fail('Opening a document must not delete an entry'),
      openOriginalDocument: (id) async { opened.add(id); },
    ))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Roster\nHistory'));
    await tester.pumpAndSettle();
    expect(find.text('48H'), findsNothing);
    expect(find.text('7D'), findsNothing);
    expect(find.text('10D'), findsNothing);
    for (final row in ['current', 'first', 'second', 'ten']) {
      final target = find.byKey(ValueKey('history-original-sheet:$row:2027-01-06'));
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
      expect(find.text('Revert to this entry?'), findsNothing);
    }
    expect(opened, ['48h-original', '7d-first', '7d-second', '10d-original']);
    final missing = find.text('Original upload unavailable');
    await tester.ensureVisible(missing);
    expect(missing, findsOneWidget);
    expect(find.byType(OutlinedButton), findsNWidgets(4));
    expect(tester.takeException(), isNull);
  });
}
