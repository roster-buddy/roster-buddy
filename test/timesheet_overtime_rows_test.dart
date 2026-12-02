import 'package:flutter_test/flutter_test.dart';
import 'package:roster_buddy/features/pay/timesheet_overtime_rows.dart';

void main() {
  test('reads explicit overtime and keeps both overnight clock times', () {
    final rows = timesheetOvertimeRows('''
Monday 07/12/26 16:00 00:45 08.75 O 16:00 01:05 09.08
Tuesday 08/12/2026 00:00 00:00 00.00 RW 12:00 20:00 08.00
Wednesday 09/12/26 08:00 16:00 08.00
''').toList();
    expect(rows.single, (
      date: '2026-12-07', plannedOn: '16:00', plannedOff: '00:45',
      workedOn: '16:00', workedOff: '01:05',
    ));
  });

  test('Tuesday follows the date, including when the date is Tuesday', () {
    expect(followingTuesday(DateTime(2026, 12, 7)), DateTime(2026, 12, 8));
    expect(followingTuesday(DateTime(2026, 12, 8)), DateTime(2026, 12, 15));
  });
}
