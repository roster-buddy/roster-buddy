import 'package:flutter_test/flutter_test.dart';

import '../../../lib/core/models/duty.dart';
import '../../../lib/core/models/duty_type.dart';
import '../../../lib/core/models/roster_source.dart';

void main() {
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
