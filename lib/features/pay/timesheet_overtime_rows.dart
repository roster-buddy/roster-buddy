typedef TimesheetOvertimeRow = ({
  String date,
  String plannedOn,
  String plannedOff,
  String workedOn,
  String workedOff,
});

typedef TimesheetAttendanceRow = ({
  String date,
  String plannedOn,
  String plannedOff,
  String workedOn,
  String workedOff,
  String type,
});

int timesheetDuration(String on, String off) {
  int clock(String value) {
    final parts = value.split(':').map(int.parse).toList();
    return parts[0] * 60 + parts[1];
  }
  return (clock(off) - clock(on) + 1440) % 1440;
}

int timesheetExtraMinutes(TimesheetAttendanceRow row) =>
    timesheetDuration(row.workedOn, row.workedOff) -
    timesheetDuration(row.plannedOn, row.plannedOff);

/// Read explicit payroll attendance rows, independently of local duty edits.
Iterable<TimesheetOvertimeRow> timesheetOvertimeRows(String text) sync* {
  for (final row in timesheetAttendanceRows(text)) {
    if (row.type == 'O') {
      yield (date: row.date, plannedOn: row.plannedOn,
        plannedOff: row.plannedOff, workedOn: row.workedOn,
        workedOff: row.workedOff);
    }
  }
}


Iterable<TimesheetAttendanceRow> timesheetAttendanceRows(String text) sync* {
  const clock = r'((?:[01]\d|2[0-3]):[0-5]\d)';
  final pattern = RegExp(
    r'\b(\d{2})/(\d{2})/(\d{4}|\d{2})\s+' +
        '$clock\\s+$clock' +
        r'\s+\d{1,2}[.,]\d{2}\s+' +
        '(?:$clock\\s+$clock\\s+\\d{1,2}[.,]\\d{2}\\s+)?' +
        r'(O|RW)\s+' +
        '$clock\\s+$clock',
  );
  for (final line in text.split('\n')) {
    for (final m in pattern.allMatches(line)) {
      final year = m[3]!;
      final date = DateTime.tryParse('${year.length == 2 ? '20$year' : year}-${m[2]}-${m[1]}');
      if (date == null || date.day != int.parse(m[1]!) || date.month != int.parse(m[2]!)) continue;
      yield (
        date: '${year.length == 2 ? '20$year' : year}-${m[2]}-${m[1]}',
        plannedOn: m[4]!,
        plannedOff: m[5]!,
        workedOn: m[9]!,
        workedOff: m[10]!,
        type: m[8]!,
      );
    }
  }
}

DateTime followingTuesday(DateTime date) {
  final days = (DateTime.tuesday - date.weekday + 7) % 7;
  return DateTime(date.year, date.month, date.day + (days == 0 ? 7 : days));
}
