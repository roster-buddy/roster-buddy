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

  test('reads overtime and rest-day work independently and handles midnight', () {
    final rows = timesheetAttendanceRows('''
Monday 01/02/27 15:11 23:56 08.75 O 15:11 01:00 09.82
Tuesday 02/02/27 00:00 00:00 00.00 RW 05:04 13:54 08.83
Wednesday 03/02/27 08:00 16:00 08.00 08:00 16:30 08.50 O 08:00 17:00 09.00
Thursday 04/02/27 08:00 16:00 08.00 AL
''').toList();
    expect(rows.length, 3);
    expect(timesheetExtraMinutes(rows.first), 64);
    expect(rows[1].type, 'RW');
    expect(timesheetDuration(rows[1].workedOn, rows[1].workedOff), 530);
    expect(timesheetExtraMinutes(rows.last), 60);
  });

  test('recovers OCR zero for overtime and marks missing codes as uncertain', () {
    final rows = timesheetAttendanceRows('''
Monday 01/02/27 15:11 23:56 08.75 0 15:11 01:00 09.82
Tuesday 02/02/27 08:00 16:00 08.00 08:00 17:00 09.00
Wednesday 03/02/27 00:00 00:00 00.00 0 08:00 17:00 09.00
Thursday 04/02/27 08:00 16:00 08.00 O 08:00 15:00 07.00
''').toList();
    expect(rows.length, 2);
    expect(rows.first.type, 'O');
    expect(rows.last.type, 'O?');
    expect(timesheetExtraMinutes(rows.first), 64);
    expect(mergeTimesheetRows([rows.first, rows.first]).length, 1);
  });

  test('Tuesday follows the date, including when the date is Tuesday', () {
    expect(followingTuesday(DateTime(2026, 12, 7)), DateTime(2026, 12, 8));
    expect(followingTuesday(DateTime(2026, 12, 8)), DateTime(2026, 12, 15));
  });
}
