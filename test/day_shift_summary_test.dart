import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roster_buddy/core/models/duty.dart';
import 'package:roster_buddy/core/models/duty_type.dart';
import 'package:roster_buddy/core/models/roster_source.dart';
import 'package:roster_buddy/features/authentication/home_screen.dart';
import 'package:roster_buddy/features/roster/book_off_reason.dart';

void main() {
  test('book-off reasons round-trip without replacing existing duty remarks', () {
    const prior = 'Route refresh\nExisting note';
    final first = BookOffReason(previousRemarks: prior,
      reasons: {'Delay', 'Overtime'}, notes: 'Late arrival\nSecond line');
    final saved = BookOffReason.fromRemarks(first.remarks);
    expect(saved.previousRemarks, prior);
    expect(saved.reasons, {'Overtime', 'Delay'});
    expect(saved.notes, 'Late arrival\nSecond line');
    expect(saved.remarks, first.remarks);
    expect(BookOffReason.fromRemarks(prior).remarks, prior);
  });

  testWidgets('changing finish allows multiple reasons and saves notes with the times', (tester) async {
    final today = DateTime.now();
    String? savedOn, savedOff, savedRemarks;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: DayShiftSummary(
      date: today, annualLeave: false,
      duty: Duty(date: today, source: RosterSource.fortyEightHour,
        dutyType: DutyType.working, turnNumber: '205', bookOn: '05:04',
        bookOff: '13:54', remarks: 'Amended Turn'),
      onChanged: () {},
      saveTimes: (on, off, remarks) async {
        savedOn = on; savedOff = off; savedRemarks = remarks;
      },
    ))));
    await tester.tap(find.text('Edit times'));
    await tester.pump();
    await tester.enterText(find.byType(TextField).at(1), '1454');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Reason for book-off change'), findsOneWidget);
    expect(savedOff, isNull);
    await tester.tap(find.text('Overtime'));
    await tester.tap(find.text('Delay'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Notes (optional)'), 'Late running');
    await tester.tap(find.text('Save times'));
    await tester.pumpAndSettle();
    expect(savedOn, '05:04');
    expect(savedOff, '14:54');
    expect(savedRemarks, 'Amended Turn\nBook-off reason: Overtime, Delay\nBook-off notes: Late running');
  });


  test('Sunday availability distinguishes booked duties from rest days', () {
    final sunday = DateTime(2026, 12, 6);
    final booked = Duty(date: sunday, source: RosterSource.baseRoster,
        dutyType: DutyType.working, turnNumber: '215');
    final unavailable = Duty(date: sunday, source: RosterSource.annualLeave,
        dutyType: DutyType.unavailable, rawText: 'permanent_sunday_unavailable');
    final amendedRest = Duty(date: sunday, source: RosterSource.sevenDay,
        dutyType: DutyType.restDay);
    expect(sundayAvailabilityNeedsRdw([booked, unavailable]), isFalse);
    expect(sundayPublishedDuty([booked, unavailable]), booked);
    expect(sundayAvailabilityNeedsRdw([booked, unavailable, amendedRest]), isTrue);
    expect(sundayPublishedDuty([booked, unavailable, amendedRest]), amendedRest);
    expect(sundayAvailabilityNeedsRdw([amendedRest]), isTrue);
  });

  testWidgets('Edit times opens numeric input with Finish selected first',
      (tester) async {
    final today = DateTime.now();
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      body: DayShiftSummary(
        date: today,
        annualLeave: false,
        duty: Duty(date: today, source: RosterSource.sevenDay,
          dutyType: DutyType.working, turnNumber: '215',
          bookOn: '17:11', bookOff: '01:31'),
        onChanged: () {},
      ),
    )));
    expect(tester.testTextInput.isVisible, isFalse);
    await tester.tap(find.text('Edit times'));
    await tester.pump();
    final fields = tester.widgetList<TextField>(find.byType(TextField)).toList();
    expect(fields[1].focusNode!.hasFocus, isTrue);
    expect(fields[1].controller!.text, '0131');
    expect(fields[1].controller!.selection,
      const TextSelection(baseOffset: 0, extentOffset: 4));
    expect(fields[1].keyboardType, TextInputType.number);
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.tap(find.byType(TextField).first);
    await tester.pump();
    expect(fields[0].focusNode!.hasFocus, isTrue);
    await tester.tap(find.byTooltip('Cancel time edit'));
    await tester.pump();
    expect(find.text('Edit times'), findsOneWidget);
    expect(tester.testTextInput.isVisible, isFalse);
  });
  testWidgets('status cards match rest, leave and review calendar colours',
      (tester) async {
    for (final entry in [
      (DutyType.restDay, const Color(0xFFB88700), 'Rest day'),
      (DutyType.annualLeave, const Color(0xFFD64545), 'Annual leave'),
      (DutyType.unknown, const Color(0xFF1769AA), 'Review duty'),
    ]) {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: DayShiftSummary(
        key: ValueKey(entry.$1),
        date: DateTime(2026, 11, 24), annualLeave: false,
        duty: Duty(date: DateTime(2026, 11, 24),
          source: RosterSource.sevenDay, dutyType: entry.$1,
          remarks: entry.$1 == DutyType.unknown ? 'Turn could not be identified' : null),
        onChanged: () {},
      ))));
      final card = tester.widget<Container>(find.byKey(const ValueKey('day-status-card')));
      final decoration = card.decoration! as BoxDecoration;
      expect((decoration.border! as Border).left.color, entry.$2);
      expect(find.text(entry.$3), findsOneWidget);
      if (entry.$1 == DutyType.annualLeave) {
        expect(find.byIcon(Icons.flight_takeoff), findsOneWidget);
        expect(find.byType(TextField), findsNothing);
      }
      if (entry.$1 == DutyType.unknown) {
        expect(find.text('Needs review'), findsOneWidget);
        expect(find.text('Turn could not be identified'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('missing roster stays neutral and leave hides underlying work',
      (tester) async {
    final date = DateTime(2026, 11, 7);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: DayShiftSummary(
      key: const ValueKey('missing'), date: date, annualLeave: false,
      duty: null, onChanged: () {},
    ))));
    expect(find.text('No roster information'), findsOneWidget);
    expect(find.text('Needs review'), findsNothing);
    final card = tester.widget<Container>(find.byKey(const ValueKey('day-status-card')));
    expect(((card.decoration! as BoxDecoration).border! as Border).left.color,
      const Color(0xFF52667A));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: DayShiftSummary(
      key: const ValueKey('leave'), date: date, annualLeave: true,
      duty: Duty(date: date, source: RosterSource.sevenDay,
        dutyType: DutyType.working, bookOn: '11:00', bookOff: '12:00'),
      onChanged: () {},
    ))));
    expect(find.text('Annual leave'), findsOneWidget);
    expect(find.byIcon(Icons.flight_takeoff), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('unavailable Sunday can view the booked job card without changing availability',
      (tester) async {
    final date = DateTime(2026, 12, 27);
    final booked = Duty(date: date, source: RosterSource.baseRoster,
      dutyType: DutyType.working, turnNumber: '104',
      bookOn: '08:43', bookOff: '17:14');
    Duty? viewed;
    var changes = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: DayShiftSummary(
      date: date, annualLeave: false,
      duty: Duty(date: date, source: RosterSource.annualLeave,
        dutyType: DutyType.unavailable, rawText: 'permanent_sunday_unavailable'),
      loadRosteredShift: (day) async {
        expect(day, date);
        return booked;
      },
      openRosteredJobCard: (shift) async { viewed = shift; },
      onChanged: () { changes++; },
    ))));
    await tester.pumpAndSettle();
    expect(find.text('Unavailable'), findsOneWidget);
    expect(find.text('Rostered shift · Turn 104'), findsOneWidget);
    expect(find.text('View Job Card'), findsOneWidget);
    await tester.tap(find.text('View Job Card'));
    await tester.pumpAndSettle();
    expect(viewed, same(booked));
    expect(changes, 0);
    expect(find.text('Unavailable'), findsOneWidget);
    expect(find.text('Make myself available'), findsOneWidget);
  });

  testWidgets('unavailable Sunday without a booked turn has no job card action',
      (tester) async {
    final date = DateTime(2026, 12, 27);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: DayShiftSummary(
      date: date, annualLeave: false,
      duty: Duty(date: date, source: RosterSource.annualLeave,
        dutyType: DutyType.unavailable, rawText: 'permanent_sunday_unavailable'),
      loadRosteredShift: (_) async => null,
      onChanged: () {},
    ))));
    await tester.pumpAndSettle();
    expect(find.text('View Job Card'), findsNothing);
    expect(find.text('Make myself available'), findsOneWidget);
  });

  testWidgets('job card and shift rows share the same centre divider', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final date = DateTime(2027, 1, 4);
    var opened = 0;
    await tester.pumpWidget(MaterialApp(theme: ThemeData.dark(), home: Scaffold(
      body: DayShiftSummary(date: date, annualLeave: false,
        duty: Duty(date: date, source: RosterSource.baseRoster,
          dutyType: DutyType.working, turnNumber: '206', bookOn: '05:10', bookOff: '13:59'),
        jobCardButton: FilledButton(onPressed: () { opened++; }, child: const Text('Open LTP Job Card')),
        onChanged: () {},
      ),
    )));
    final top = tester.getCenter(find.byKey(const ValueKey('shift-centre-divider')));
    final bottom = tester.getCenter(find.byKey(const ValueKey('action-centre-divider')));
    expect(top.dx, closeTo(bottom.dx, .01));
    await tester.tap(find.text('Open LTP Job Card'));
    expect(opened, 1);
    expect(tester.takeException(), isNull);
  });

}
