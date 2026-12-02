typedef TimesheetOvertimeRow = ({
  String date,
  String plannedOn,
  String plannedOff,
  String workedOn,
  String workedOff,
});

/// Read explicit overtime rows from the payroll timesheet layout.
Iterable<TimesheetOvertimeRow> timesheetOvertimeRows(String text) sync* {
  const clock = r'((?:[01]\d|2[0-3]):[0-5]\d)';
  final pattern = RegExp(
    r'\b(\d{2})/(\d{2})/(\d{4}|\d{2})\s+' +
        '$clock\\s+$clock' +
        r'\s+\d{1,2}[.,]\d{2}\s+O\s+' +
        '$clock\\s+$clock',
  );
  for (final line in text.split('\n')) {
    for (final m in pattern.allMatches(line)) {
      final year = m[3]!;
      yield (
        date: '${year.length == 2 ? '20$year' : year}-${m[2]}-${m[1]}',
        plannedOn: m[4]!,
        plannedOff: m[5]!,
        workedOn: m[6]!,
        workedOff: m[7]!,
      );
    }
  }
}

DateTime followingTuesday(DateTime date) {
  final days = (DateTime.tuesday - date.weekday + 7) % 7;
  return DateTime(date.year, date.month, date.day + (days == 0 ? 7 : days));
}
