import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roster_buddy/core/models/duty.dart';
import 'package:roster_buddy/core/models/duty_type.dart';
import 'package:roster_buddy/core/models/roster_source.dart';
import 'package:roster_buddy/features/smart_scan/scan_duty_editor.dart';

Duty _duty({
  DutyType type = DutyType.working,
  String? code,
  String? on = '06:10',
  String? off = '14:20',
}) => Duty(
  date: DateTime(2026, 9, 1),
  source: RosterSource.sevenDay,
  dutyType: type,
  payrollNumber: '6789',
  driverName: 'A Example',
  turnNumber: '564',
  bookOn: on,
  bookOff: off,
  rosteredMinutes: 490,
  amendmentCode: code,
  rawText: 'Synthetic row',
  pageNumber: 1,
);

Future<void> _openEditor(
  WidgetTester tester,
  Duty initial,
  ValueChanged<Duty?> onSave,
) async {
  await tester.binding.setSurfaceSize(const Size(800, 1000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async => onSave(
              await showDialog<Duty>(
                context: context,
                builder: (_) => ScanDutyEditor(
                  source: RosterSource.sevenDay,
                  initial: initial,
                ),
              ),
            ),
            child: const Text('Edit record'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Edit record'));
  await tester.pumpAndSettle();
}

Future<void> _choose(WidgetTester tester, String label) async {
  await tester.tap(find.byType(DropdownButtonFormField<String>));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

Future<void> _save(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(FilledButton, 'Use these values'));
  await tester.pumpAndSettle();
}

void _expectNoShift(Duty duty) {
  expect(duty.turnNumber, isNull);
  expect(duty.bookOn, isNull);
  expect(duty.bookOff, isNull);
  expect(duty.rosteredMinutes, isNull);
}

void main() {
  testWidgets('plain Rest day removes old duty fields and working code', (
    tester,
  ) async {
    Duty? saved;
    await _openEditor(tester, _duty(code: 'RDW'), (value) => saved = value);
    await _choose(tester, 'Rest day');
    expect(find.text('Turn'), findsNothing);
    await _save(tester);
    expect(saved!.dutyType, DutyType.restDay);
    expect(saved!.source, RosterSource.sevenDay);
    expect(saved!.amendmentCode, isNull);
    expect(saved!.driverName, 'A Example');
    expect(saved!.payrollNumber, '6789');
    expect(saved!.pageNumber, 1);
    expect(saved!.rawText, 'Synthetic row');
    _expectNoShift(saved!);
  });

  testWidgets('RDW is a working duty and keeps valid shift details', (
    tester,
  ) async {
    Duty? saved;
    await _openEditor(tester, _duty(), (value) => saved = value);
    await _choose(tester, 'Rest-day working (RDW)');
    await _save(tester);
    expect(saved!.dutyType, DutyType.working);
    expect(saved!.amendmentCode, 'RDW');
    expect(saved!.remarks, contains('(RDW)'));
    expect(saved!.turnNumber, '564');
    expect(saved!.bookOn, '06:10');
    expect(saved!.bookOff, '14:20');
    expect(saved!.rosteredMinutes, 490);
  });

  testWidgets('a legacy RW code opens with the RDW option selected', (
    tester,
  ) async {
    Duty? saved;
    await _openEditor(tester, _duty(code: 'RW'), (value) => saved = value);
    expect(find.text('Rest-day working (RDW)'), findsOneWidget);
    await _save(tester);
    expect(saved!.amendmentCode, 'RDW');
  });

  testWidgets('RDW does not save without both booked times', (tester) async {
    Duty? saved;
    await _openEditor(tester, _duty(off: null), (value) => saved = value);
    await _choose(tester, 'Rest-day working (RDW)');
    await _save(tester);
    expect(saved, isNull);
    expect(find.text('Enter the booked time for RDW'), findsOneWidget);
  });

  for (final (label, code, type) in [
    ('ND — available, no shift allocated', 'ND', DutyType.restDay),
    ('NDNA — unavailable, no shift allocated', 'NDNA', DutyType.unavailable),
    ('Annual leave', 'ALD', DutyType.annualLeave),
  ]) {
    testWidgets('$label does not retain old working details', (tester) async {
      Duty? saved;
      await _openEditor(tester, _duty(), (value) => saved = value);
      await _choose(tester, label);
      await _save(tester);
      expect(saved!.dutyType, type);
      expect(saved!.amendmentCode, code);
      _expectNoShift(saved!);
    });
  }

  testWidgets('existing weekly leave code is preserved without duty fields', (
    tester,
  ) async {
    Duty? saved;
    await _openEditor(
      tester,
      _duty(type: DutyType.annualLeave, code: 'ALW'),
      (value) => saved = value,
    );
    await _save(tester);
    expect(saved!.dutyType, DutyType.annualLeave);
    expect(saved!.amendmentCode, 'ALW');
    _expectNoShift(saved!);
  });
}
