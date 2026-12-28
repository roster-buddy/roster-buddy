import 'package:flutter_test/flutter_test.dart';
import 'package:roster_buddy/features/pay/timesheet_overtime_rows.dart';
import 'package:roster_buddy/features/smart_scan/smart_scan_result.dart';

import 'package:roster_buddy/features/pay/overtime_timesheet_section.dart';
import 'package:roster_buddy/core/models/duty_type.dart';

void main() {
  test('block weeks allow every arrangement of four AL and two ND days', () {
    var patterns = 0;
    for (var first = 0; first < 5; first++) {
      for (var second = first + 1; second < 6; second++) {
        patterns++;
        for (var day = 0; day < 6; day++) {
          final off = day == first || day == second;
          expect(timesheetAbsenceMatches(off ? 'ND' : 'AL', DutyType.annualLeave,
              zeroTimes: off, remarks: 'Winter block annual leave'),
              isTrue, reason: 'ND positions $first and $second, checking day $day');
        }
      }
    }
    expect(patterns, 15);
  });
  test('recover a two-clock shift but reject attendance and invalid totals', () {
    final times = <String, Set<({String on, String off})>>{};
    recoverOrdinaryClocks(['Monday 21/12/26 = 05:10 13:59',
      '22/12/26 05:10 13:59 02.00', '23/12/26 05:10 13:59 RW 05:10 14:00',
      '24/12/26 00:00 00:00'],
      {'2026-12-21','2026-12-22','2026-12-23','2026-12-24'}, times);
    expect(times.keys.single,'2026-12-21');
    expect(times.values.single.single,(on:'05:10',off:'13:59'));
  });
  test('December block week covers four AL days and two ND days despite base shifts', () {
    const week = ['AL','AL','AL','AL','ND','ND'];
    for (var i = 0; i < week.length; i++) {
      expect(timesheetAbsenceMatches(week[i], DutyType.annualLeave,
          zeroTimes: i >= 4, remarks: 'Winter block annual leave'),
          isTrue, reason: 'December ${7+i}');
    }
    for (final label in ['AW', 'Summer block annual leave – first week',
        'Winter block annual leave – Moved block annual leave']) {
      expect(timesheetAbsenceMatches('ND', DutyType.annualLeave,
          zeroTimes: true, remarks: label), isTrue);
    }
    for (final label in [null, 'Floating annual leave', 'Floating annual leave – block leave']) {
      expect(timesheetAbsenceMatches('ND', DutyType.annualLeave,
          zeroTimes: true, remarks: label), isFalse);
    }
    expect(timesheetAbsenceMatches('ND', DutyType.annualLeave,
        zeroTimes: false, remarks: 'Winter block annual leave'), isFalse);
    expect(timesheetAbsenceMatches('ND', DutyType.unavailable, zeroTimes: true), isTrue);
    expect(timesheetAbsenceMatches('ND', DutyType.restDay, zeroTimes: false), isFalse);
  });

  test('original-scale second reading recovers missed codes and Monday clocks', () {
    const original = '''Friday 25/12/26 06:00 14:45 08.75 BH
Monday 21/12/26 05:10 13:59 08.82
Saturday 12/12/26 00:00 00:00 00.00 ND
Friday 11/12/26 00:00 00:00 00.00 ND
Wednesday 09/12/26 05:30 14:15 08.75 AL
Tuesday 08/12/26 04:50 13:35 08.75 AL
Monday 07/12/26 04:48 12:10 07.37 AL''';
    final missing = timesheetDayCodes([original.replaceAll(' AL', '').replaceAll(' BH', '')]);
    final planned = <String, Set<({String on, String off})>>{
      '2026-12-25': {(on:'06:00', off:'14:45')},
    };
    final dates = recoverTimesheetFields([original], missing, planned);
    expect(dates, containsAll(['2026-12-07','2026-12-08','2026-12-09',
        '2026-12-21','2026-12-25']));
    expect(planned['2026-12-21']!.single, (on:'05:10',off:'13:59'));
    expect(missing['2026-12-25'], {'BH'});
    expect(missing['2026-12-08'], {'AL'});
    recoverTimesheetFields(['08/12/26 04:50 13:35 08.75 ND'], missing, planned);
    expect(missing['2026-12-08'], {'AL','ND'});
    final codes = timesheetDayCodes(['Friday 25/12/26 06:00 14:45 08.75', original]);
    expect(codes['2026-12-25'], {'BH'});
    for (final day in ['07','08','09']) {
      expect(codes['2026-12-$day'], {'AL'});
    }
    for (final day in ['11','12']) {
      expect(codes['2026-12-$day'], {'ND'});
    }
    expect(timesheetPlannedRows(original).elementAt(1),
        (date:'2026-12-21', on:'05:10', off:'13:59'));
  });
  test('four weeks, missing 21 December and out-of-order readings', () {
    final keys = List.generate(28, (i) => DateTime.utc(2026,11,29+i)
        .toIso8601String().substring(0,10));
    final calendar = timesheetCalendar([...keys.skip(10), ...keys.take(10), keys.last]
        .where((k) => k != '2026-12-21'));
    expect(calendar, keys.reversed.toList());
    expect(timesheetCalendar([for (final i in [1,2,3,15,16,17,18,19,20,23]) keys[i]]),
        keys.reversed.toList());
    expect(timesheetCalendar([keys.first]), [keys.first]);
    final codes = timesheetDayCodes(['Monday 21/12/26 05:10 13:59\n'
        'Saturday 26/12/26 06:16 15:22 09.10 BH\n'
        'Sunday 20/12/26 00:00 00:00 00.00 ND\nThursday 10/12/26 07:00 15:45 08.75 AL']);
    expect(codes['2026-12-21'], isEmpty);
    expect(codes['2026-12-26'], {'BH'});
    expect(codes['2026-12-20'], {'ND'});
    expect(codes['2026-12-10'], {'AL'});
    expect(timesheetAbsenceMatches('AL', DutyType.annualLeave, zeroTimes:false), isTrue);
    expect(timesheetAbsenceMatches('BH', DutyType.publicHoliday, zeroTimes:false), isTrue);
    expect(timesheetAbsenceMatches('ND', DutyType.restDay, zeroTimes:true), isTrue);
    expect(timesheetAbsenceMatches('AL', DutyType.working, zeroTimes:false), isFalse);
    expect(timesheetAbsenceMatches('ND', DutyType.working, zeroTimes:true), isFalse);
  });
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
    expect(timesheetExtraMinutes(rows.last), 30);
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

  test('recognises all overtime and RW rows in a four-week layout', () {
    final text = '''
Monday 01/02/27 13:59 22:44 08.75 0 13:59 23:25 09.43
Wednesday 03/02/27 00:00 00:00 00.00 RW 13:37 23:11 09.57
Friday 05/02/27 04:48 12:10 07.37 o 04:48 13:10 08.37
Saturday 06/02/27 05:28 14:13 08.75 O 05:28 14:27 08.98
Tuesday 09/02/27 00:00 00:00 00.00 RW 05:04 13:54 08.83
Wednesday 10/02/27 13:37 22:22 08.75 O 13:37 23:11 09.57
Friday 12/02/27 00:00 00:00 00.00 RW 13:16 22:18 09.03
Monday 15/02/27 15:11 23:56 08.75 0 15:11 01:00 09.82
Tuesday 16/02/27 15:11 23:56 08.75 O 15:11 01:11 10.00
Wednesday 17/02/27 00:00 00:00 00.00 RW 05:16 14:08 08.87
Thursday 18/02/27 00:00 00:00 00.00 RW 08:11 17:10 08.98
Friday 19/02/27 08:00 16:00 08.00
''';
    final rows = timesheetAttendanceRows(text).toList();
    final overtime = rows.where((row) => row.type == 'O');
    expect(overtime.length, 6);
    expect(overtime.fold<int>(0, (total, row) => total + timesheetExtraMinutes(row)), 303);
    expect(rows.where((row) => row.type == 'RW').length, 5);
    expect(timesheetReadDates(text).length, 12);
  });

  test('reads planned time without treating it as an explicit overtime code', () {
    const row = 'Tuesday 01/12/26 13:37 23:11 09.57';
    expect(timesheetAttendanceRows(row), isEmpty);
    expect(timesheetPlannedRows(row).single,
        (date: '2026-12-01', on: '13:37', off: '23:11'));
  });

  test('right-column evidence recovers missing O but never middle rostered time', () {
    SmartScanTextLine cell(String text, double x, double y, [double width = 24]) =>
        SmartScanTextLine(text: text, left: x, top: y, right: x + width, bottom: y + 10);
    final page = SmartScanResult(fullText: '', lines: [
      cell('Hours', 200, 0), cell('Type', 260, 0),
      cell('From', 300, 0), cell('To', 350, 0), cell('Hours', 400, 0),
      cell('Wednesday 18/11/26 13:37 22:22 08.75', 0, 20, 150),
      cell('13:37', 300, 20), cell('23:11', 350, 20), cell('09.57', 400, 20),
      cell('Thursday 19/11/26 08:00 16:00 08.00', 0, 40, 150),
      cell('08:00 17:00 09.00', 155, 40, 75),
      cell('Friday 20/11/26 00:00 00:00 00.00', 0, 60, 150),
      cell('RW', 260, 60), cell('13:16', 300, 60), cell('22:18', 350, 60),
      cell('09.03', 400, 60),
      cell('Saturday 21/11/26 08:00 16:00 08.00', 0, 80, 150),
      cell('AL', 260, 80), cell('08:00', 300, 80),
      cell('17:00', 350, 80), cell('09.00', 400, 80),
    ]);
    final rows = timesheetColumnAttendanceRows(page).toList();
    expect(rows.length, 2);
    expect(rows.first.type, 'O');
    expect(timesheetExtraMinutes(rows.first), 49);
    expect(rows.last.type, 'RW');
    expect(timesheetDuration(rows.last.workedOn, rows.last.workedOff), 542);
    final ambiguous = timesheetAttendanceRows(
        'Wednesday 18/11/26 13:37 22:22 08.75 13:37 23:11 09.57');
    expect(mergeTimesheetRows([...rows, ...ambiguous])
        .firstWhere((row) => row.date == '2026-11-18').type, 'O');
  });

  test('actual rostered times take precedence over empty or populated planned times', () {
    const text = '''
Thursday 17/12/26 00:00 00:00 00.00 16:05 00:50 08.75 O 16:05 00:56 08.85
Tuesday 15/12/26 00:00 00:00 00.00 RW 04:56 12:58 08.03
Monday 14/12/26 00:00 00:00 00.00 05:04 13:54 08.83 OW 05:04 14:54 09.83
Saturday 19/12/26 00:00 00:00 00.00 16:19 01:04 08.75
Friday 18/12/26 16:00 00:00 08.00
Sunday 20/12/26 14:00 22:00 08.00 15:00 23:00 08.00 O 15:00 23:30 08.50
''';
    final rows = timesheetAttendanceRows(text).toList();
    final thursday = rows.firstWhere((r) => r.date == '2026-12-17');
    expect(thursday.plannedOn, '16:05');
    expect(thursday.plannedOff, '00:50');
    expect(timesheetExtraMinutes(thursday), 6);
    final tuesday = rows.firstWhere((r) => r.date == '2026-12-15');
    expect(tuesday.type, 'RW');
    expect(timesheetDuration(tuesday.workedOn, tuesday.workedOff), 482);
    final monday = rows.firstWhere((r) => r.date == '2026-12-14');
    expect(monday.type, 'OW');
    expect(timesheetExtraMinutes(monday), 60);
    expect(timesheetOvertimeRows(text).length, 3);
    expect(rows.any((r) => r.date == '2026-12-19'), isFalse);
    final booked = {for (final r in timesheetPlannedRows(text)) r.date: r};
    expect(booked['2026-12-19']!.on, '16:19');
    expect(booked['2026-12-19']!.off, '01:04');
    expect(booked['2026-12-18']!.off, '00:00');
    expect(booked['2026-12-20']!.on, '15:00');
  });

  test('positioned actual-only row is separate from attendance', () {
    SmartScanTextLine cell(String text, double x, double y, [double width = 24]) =>
        SmartScanTextLine(text: text, left: x, top: y, right: x + width, bottom: y + 10);
    final page = SmartScanResult(fullText: '', lines: [
      cell('Hours', 200, 0), cell('Type', 260, 0),
      cell('From', 300, 0), cell('To', 350, 0), cell('Hours', 400, 0),
      cell('Thursday 17/12/26 00:00 00:00 00.00', 0, 20, 150),
      cell('16:05 00:50 08.75', 155, 20, 75),
      cell('O', 260, 20), cell('16:05', 300, 20),
      cell('00:56', 350, 20), cell('08.85', 400, 20),
      cell('Monday 14/12/26 00:00 00:00 00.00', 0, 30, 150),
      cell('05:04 13:54 08.83', 155, 30, 75),
      cell('OW', 260, 30), cell('05:04', 300, 30),
      cell('14:54', 350, 30), cell('09.83', 400, 30),
      cell('Saturday 19/12/26 00:00 00:00 00.00', 0, 40, 150),
      cell('16:19 01:04 08.75', 155, 40, 75),
    ]);
    final attendance = timesheetColumnAttendanceRows(page).toList();
    expect(attendance.length, 2);
    expect(timesheetExtraMinutes(attendance.first), 6);
    expect(attendance.last.type, 'OW');
    expect(timesheetExtraMinutes(attendance.last), 60);
    final rostered = timesheetColumnRosteredRows(page).toList();
    expect(rostered.last, (date: '2026-12-19', on: '16:19',
        off: '01:04', attendanceEmpty: true));
  });

  test('OW stays distinct from O; legacy saved OW? keeps code', () {
    final row = timesheetAttendanceRows(
        'Thursday 17/12/26 16:05 00:50 08.75 O 16:05 00:56 08.85').single;
    final uncertain = (date: row.date, plannedOn: row.plannedOn,
      plannedOff: row.plannedOff, workedOn: row.workedOn, workedOff: row.workedOff,
      type: 'OW?');
    expect(mergeTimesheetRows([row, uncertain]).length, 2);
    expect(mergeTimesheetRows([uncertain]).single.type, 'OW');
    final rw = (date: row.date, plannedOn: row.plannedOn,
      plannedOff: row.plannedOff, workedOn: row.workedOn, workedOff: row.workedOff,
      type: 'RW');
    expect(mergeTimesheetRows([row, rw]).length, 2);
  });

  test('Tuesday follows the date, including when the date is Tuesday', () {
    expect(followingTuesday(DateTime(2026, 12, 7)), DateTime(2026, 12, 8));
    expect(followingTuesday(DateTime(2026, 12, 8)), DateTime(2026, 12, 15));
  });
}
