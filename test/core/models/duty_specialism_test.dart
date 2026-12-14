import 'package:flutter_test/flutter_test.dart';

import '../../../lib/core/models/duty.dart';
import '../../../lib/core/models/duty_type.dart';
import '../../../lib/core/models/roster_source.dart';

void main() {
  test('standby turns display a label but retain the original numeric code', () {
    for (final code in ['9001', '9002', '9003', '9004']) {
      final duty = Duty(date: DateTime(2026, 12, 19),
        source: RosterSource.baseRoster, dutyType: DutyType.working,
        turnNumber: code, bookOn: '16:19', bookOff: '01:04');
      expect(duty.isStandby, isTrue);
      expect(duty.displayTurnNumber, 'Standby');
      expect(duty.displayTurnLabel, 'Standby');
      expect(duty.turnNumber, code);
      expect(duty.bookOn, '16:19');
      expect(duty.bookOff, '01:04');
      expect(duty.isSpare, isFalse);
    }
    for (final code in ['9000', '9005', '204']) {
      expect(Duty.isStandbyTurn(code), isFalse);
    }
  });

  test('safety brief turns are displayed as Brief, not spare or route refresh', () {
    for (final code in ['227', '228', '229', '230']) {
      for (final type in [DutyType.working, DutyType.training]) {
        final duty = Duty(date: DateTime(2027, 1, 1), source: RosterSource.baseRoster,
          dutyType: type, turnNumber: code);
        expect(duty.isSafetyBrief, isTrue);
        expect(duty.isSpare, isFalse);
        expect(duty.isRouteRefresh, isFalse);
        expect(duty.displayTurnNumber, 'Brief');
        expect(duty.displayTurnLabel, 'Brief');
        expect(duty.turnNumber, code);
      }
    }
    final normal = Duty(date: DateTime(2027, 1, 1), source: RosterSource.baseRoster,
      dutyType: DutyType.working, turnNumber: '231');
    expect(normal.displayTurnNumber, '231');
  });

  test('all six route refresh turns keep their printed codes but display RR', () {
    for (final code in ['221', '222', '223', '224', '225', '226', 'RR']) {
      final duty = Duty(date: DateTime(2027, 1, 1), source: RosterSource.baseRoster,
        dutyType: DutyType.working, turnNumber: code);
      expect(duty.isRouteRefresh, isTrue);
      expect(duty.displayTurnNumber, 'RR');
      expect(duty.displayTurnLabel, 'RR');
      expect(duty.turnNumber, code);
      expect(DutySpecialism.routeRefresh.matchesSheet(null, code, 'working'), isTrue);
    }
    expect(DutySpecialism.routeRefresh.matchesSheet(null, '220', 'working'), isFalse);
    expect(DutySpecialism.routeRefresh.matchesSheet(null, '227', 'working'), isFalse);
  });

  test('manual route refresh and traction training round-trip as working duties', () {
    for (final option in DutySpecialism.values) {
      final duty = Duty(
        date: DateTime(2027, 2, 22),
        source: RosterSource.manual,
        dutyType: option.dutyType,
        turnNumber: 'Sp',
        bookOn: '12:00',
        bookOff: '20:45',
        remarks: option.remarksWith('Keep these notes'),
      );
      expect(duty.dutyType.countsAsWorking, isTrue);
      expect(duty.hasTimes, isTrue);
      expect(duty.specialism, option);
      expect(duty.notesWithoutSpecialism, 'Keep these notes');
    }
  });
}
