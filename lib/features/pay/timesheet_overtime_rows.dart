import '../smart_scan/smart_scan_result.dart';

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
    if (row.type == 'O' || row.type == 'OW') {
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
        r'(OW|RW|O|0)?\s*' +
        '$clock\\s+$clock',
    caseSensitive: false,
  );
  for (final line in text.split('\n')) {
    for (final m in pattern.allMatches(line)) {
      final year = m[3]!;
      final date = DateTime.tryParse('${year.length == 2 ? '20$year' : year}-${m[2]}-${m[1]}');
      if (date == null || date.day != int.parse(m[1]!) || date.month != int.parse(m[2]!)) continue;
      final code = m[8]?.toUpperCase();
      final actualOn = m[6], actualOff = m[7];
      final (plannedOn, plannedOff) = actualOn != null && actualOff != null &&
          timesheetDuration(actualOn, actualOff) > 0
          ? (actualOn, actualOff) : (m[4]!, m[5]!);
      final planned = timesheetDuration(plannedOn, plannedOff);
      final worked = timesheetDuration(m[9]!, m[10]!);
      // OCR commonly reads the isolated letter O as digit zero. Never
      // interpret an untimed rest day as overtime or infer a missing code
      // without clearly longer worked times.
      if (code != 'RW' && (planned == 0 || worked <= planned)) continue;
      if (code == 'RW' && (planned != 0 || worked == 0)) continue;
      yield (
        date: '${year.length == 2 ? '20$year' : year}-${m[2]}-${m[1]}',
        plannedOn: plannedOn,
        plannedOff: plannedOff,
        workedOn: m[9]!,
        workedOff: m[10]!,
        type: code == 'RW' ? 'RW' : code == 'OW' ? 'OW' : code == null ? 'O?' : 'O',
      );
    }
  }
}

/// Group OCR cells by their vertical centres, using the printed text height
/// rather than a fixed pixel tolerance (screenshots have different scales).
List<List<SmartScanTextLine>> _timesheetGeometryRows(SmartScanResult page) {
  final cells = page.lines.where((line) => line.text.trim().isNotEmpty).toList();
  double centre(SmartScanTextLine line) => (line.top + line.bottom) / 2;
  cells.sort((a, b) => centre(a).compareTo(centre(b)));
  final rows = <List<SmartScanTextLine>>[];
  for (final cell in cells) {
    final height = cell.bottom - cell.top;
    if (rows.isNotEmpty) {
      final anchor = rows.last.first;
      final tolerance = ((anchor.bottom - anchor.top) + height) * 0.23;
      if ((centre(cell) - centre(anchor)).abs() <= tolerance) {
        rows.last.add(cell);
        continue;
      }
    }
    rows.add([cell]);
  }
  for (final row in rows) {
    row.sort((a, b) => a.left.compareTo(b.left));
  }
  return rows;
}

String timesheetGeometryText(SmartScanResult page) =>
    _timesheetGeometryRows(page).map((row) =>
        row.map((cell) => cell.text.trim()).join(' ')).join('\n');

/// Split by the actual printed attendance header. The left group contains
/// Planned and Actual Time if Different, never the right-hand attendance.
Iterable<({String left, String right})> _timesheetColumnRows(
    SmartScanResult page) sync* {
  double? boundary;
  for (final cells in _timesheetGeometryRows(page)) {
    final typeIndex = cells.indexWhere(
        (cell) => cell.text.trim().toLowerCase() == 'type');
    if (typeIndex >= 0) {
      // Require the actual header sequence, not a guessed page percentage.
      final after = cells.skip(typeIndex + 1)
          .map((cell) => cell.text.trim().toLowerCase()).toList();
      final before = cells.take(typeIndex).where(
          (cell) => cell.text.trim().toLowerCase() == 'hours').toList();
      boundary = before.isNotEmpty && after.length >= 3 &&
              after[0] == 'from' && after[1] == 'to' && after[2] == 'hours'
          ? (before.last.right + cells[typeIndex].left) / 2
          : null;
      continue;
    }
    final split = boundary;
    if (split == null) continue;
    // A text box straddling both groups cannot prove column membership.
    if (cells.any((cell) => cell.left < split && cell.right > split)) continue;
    final left = cells.where((cell) => cell.right <= split)
        .map((cell) => cell.text.trim()).join(' ');
    final right = cells.where((cell) => cell.left >= split)
        .map((cell) => cell.text.trim()).join(' ');
    yield (left: left, right: right);
  }
}

/// Column-aware rostered evidence, including ordinary working days.
Iterable<({String date, String on, String off, bool attendanceEmpty})>
    timesheetColumnRosteredRows(SmartScanResult page) sync* {
  for (final columns in _timesheetColumnRows(page)) {
    final rows = timesheetPlannedRows(columns.left, rosteredOnly: true).toList();
    if (rows.length != 1) continue;
    final row = rows.single;
    yield (date: row.date, on: row.on, off: row.off,
        attendanceEmpty: columns.right.isEmpty);
  }
}

/// Recover additional attendance using the printed Type/From/To/Hours
/// columns. A missing O requires matching start, longer duration and
/// consistent printed hours. OW is kept separate for rest-day overtime review.
Iterable<TimesheetAttendanceRow> timesheetColumnAttendanceRows(
    SmartScanResult page) sync* {
  final rightPattern = RegExp(
      r'^(?:(OW|RW|O|0)\s+)?((?:[01]\d|2[0-3]):[0-5]\d)\s+'
      r'((?:[01]\d|2[0-3]):[0-5]\d)\s+(\d{1,2}[.,]\d{2})$',
      caseSensitive: false);
  for (final columns in _timesheetColumnRows(page)) {
    final left = columns.left, right = columns.right;
    final planned = timesheetPlannedRows(left, rosteredOnly: true).toList();
    final m = rightPattern.firstMatch(right);
    if (planned.length != 1 || m == null) continue;
    final row = planned.single;
    final code = m[1]?.toUpperCase();
    final on = m[2]!, off = m[3]!;
    final worked = timesheetDuration(on, off);
    final booked = timesheetDuration(row.on, row.off);
    final hours = double.tryParse(m[4]!.replaceAll(',', '.'));
    if (hours == null || (hours * 60 - worked).abs() > 1) continue;
    if (code == 'RW') {
      if (booked != 0 || worked == 0) continue;
    } else {
      if (booked == 0 || worked <= booked) continue;
      if (code == null && on != row.on) continue;
    }
    yield (date: row.date, plannedOn: row.on, plannedOff: row.off,
        workedOn: on, workedOff: off, type: code == 'RW' ? 'RW' : code == 'OW' ? 'OW' : 'O');
  }
}

/// Prefer an explicitly recognised code over an inferred code with identical
/// times; retain conflicting times as separate readings for manual review.
List<TimesheetAttendanceRow> mergeTimesheetRows(
    Iterable<TimesheetAttendanceRow> rows) {
  final byTimes = <String, TimesheetAttendanceRow>{};
  for (final original in rows) {
    // Older saved scans labelled OW uncertain; retain that distinct printed
    // code instead of normalizing it to ordinary overtime.
    final row = original.type == 'OW?'
        ? (date: original.date, plannedOn: original.plannedOn,
           plannedOff: original.plannedOff, workedOn: original.workedOn,
           workedOff: original.workedOff, type: 'OW')
        : original;
    final key = '${row.date}|${row.plannedOn}|${row.plannedOff}|'
        '${row.workedOn}|${row.workedOff}';
    final existing = byTimes[key];
    if (existing == null || existing.type == 'O?') {
      byTimes[key] = row;
    } else if (row.type != 'O?' && row.type != existing.type) {
      // Different explicit codes are conflicting evidence, even with identical times.
      byTimes['$key|${row.type}'] = row;
    }
  }
  return byTimes.values.toList()..sort((a, b) => b.date.compareTo(a.date));
}

/// Dates whose printed planned-time fields were read, including ordinary
/// working days. Absence of an attendance row is not proof of missing pay.
Set<String> timesheetReadDates(String text) {
  final pattern = RegExp(r'\b(\d{2})/(\d{2})/(\d{4}|\d{2})\s+'
      r'\d{2}:[0-5]\d\s+\d{2}:[0-5]\d\s+\d{1,2}[.,]\d{2}');
  final dates = <String>{};
  for (final match in pattern.allMatches(text)) {
    final year = match[3]!;
    final value = '${year.length == 2 ? '20$year' : year}-${match[2]}-${match[1]}';
    final date = DateTime.tryParse(value);
    if (date != null && date.day == int.parse(match[1]!) &&
        date.month == int.parse(match[2]!)) dates.add(value);
  }
  return dates;
}

/// Effective rostered times: a populated middle group takes priority. For
/// flattened OCR, two nonzero groups with no code or third group are
/// ambiguous; retain the first unless geometry proves the second is rostered.
Iterable<({String date, String on, String off})> timesheetPlannedRows(
    String text, {bool rosteredOnly = false}) sync* {
  const clock = r'((?:[01]\d|2[0-3]):[0-5]\d)';
  const hours = r'\d{1,2}[.,]\d{2}';
  final pattern = RegExp(
      r'\b(\d{2})/(\d{2})/(\d{4}|\d{2})\s+' +
      '$clock\\s+$clock\\s+$hours' +
      '(?:\\s+$clock\\s+$clock\\s+$hours)?' +
      '(?:\\s+((?:OW|RW|O|0)\\s+)?$clock\\s+$clock)?',
      caseSensitive: false);
  for (final line in text.split('\n')) {
    for (final match in pattern.allMatches(line)) {
      final year = match[3]!;
      final date = '${year.length == 2 ? '20$year' : year}-${match[2]}-${match[1]}';
      final parsed = DateTime.tryParse(date);
      if (parsed == null || parsed.day != int.parse(match[1]!) ||
          parsed.month != int.parse(match[2]!)) continue;
      final firstOn = match[4]!, firstOff = match[5]!;
      final middleOn = match[6], middleOff = match[7];
      if (middleOn != null && middleOff != null &&
          timesheetDuration(middleOn, middleOff) > 0 &&
          (rosteredOnly || timesheetDuration(firstOn, firstOff) == 0 ||
              match[9] != null)) {
        yield (date: date, on: middleOn, off: middleOff);
      } else {
        yield (date: date, on: firstOn, off: firstOff);
      }
    }
  }
}

DateTime followingTuesday(DateTime date) {
  final days = (DateTime.tuesday - date.weekday + 7) % 7;
  return DateTime(date.year, date.month, date.day + (days == 0 ? 7 : days));
}

/// Keep the date even if the hours column is unreadable. Never take a code
/// from the next printed row. Multiple OCR readings can disagree.
Map<String, Set<String>> timesheetDayCodes(Iterable<String> readings) {
  final result = <String, Set<String>>{};
  final datePattern = RegExp(r'\b(\d{1,2})\s*/\s*(\d{1,2})\s*/\s*(\d{4}|\d{2})\b');
  final codePattern = RegExp(r'\b(AL|ND|BH)\b', caseSensitive: false);
  for (final text in readings) {
    for (final line in text.split('\n')) {
      final dates = datePattern.allMatches(line).toList();
      for (var i = 0; i < dates.length; i++) {
        final m = dates[i];
        final year = int.parse(m[3]!) + (m[3]!.length == 2 ? 2000 : 0);
        final month = int.parse(m[2]!);
        final day = int.parse(m[1]!);
        final date = DateTime.utc(year, month, day);
        if (date.day != day || date.month != month || year < 2000 || year > 2099) continue;
        final row = line.substring(m.end, i + 1 < dates.length ? dates[i+1].start : line.length);
        final weekday = RegExp(r'(Monday|Tuesday|Wednesday|Thursday|Friday|Saturday|Sunday)\s*$', caseSensitive: false)
            .firstMatch(line.substring(0,m.start));
        if (weekday == null && !RegExp(r'\d{1,2}:\d{2}').hasMatch(row) && !codePattern.hasMatch(row)
            && line.trim() != m[0]) continue;
        final key = date.toIso8601String().substring(0,10);
        result.putIfAbsent(key, () => <String>{}).addAll(
            codePattern.allMatches(row).map((code) => code[1]!.toUpperCase()));
      }
    }
  }
  return result;
}

/// Sunday-to-Saturday sheets. Missing days are display-only placeholders.
List<String> timesheetCalendar(Iterable<String> keys) {
  final days = keys.toSet();
  final weeks = <DateTime,int>{};
  for (final key in days) {
    final date = DateTime.parse(key + 'T00:00:00Z');
    final sunday = date.subtract(Duration(days: date.weekday % 7));
    weeks[sunday] = (weeks[sunday] ?? 0) + 1;
  }
  // Two outer weeks three Sundays apart can bracket a poorly read
  // four-week sheet. Fill even a wholly unread interior week for review.
  final starts = weeks.keys.toList()..sort();
  if (days.length >= 8 && starts.last.difference(starts.first).inDays == 21) {
    for (var i = 0; i < 28; i++) {
      days.add(starts.first.add(Duration(days:i)).toIso8601String().substring(0,10));
    }
  }
  for (final week in weeks.entries) {
    if (week.value < 4) continue;
    for (var i = 0; i < 7; i++) {
      days.add(week.key.add(Duration(days:i)).toIso8601String().substring(0,10));
    }
  }
  return days.toList()..sort((a,b) => b.compareTo(a));
}

/// Use a second reading only to fill missing fields. Conflicts remain visible.
Set<String> recoverTimesheetFields(Iterable<String> tables,
    Map<String, Set<String>> codes,
    Map<String, Set<({String on, String off})>> planned) {
  final recovered = <String>{};
  for (final table in tables) {
    for (final item in timesheetDayCodes([table]).entries) {
      if (!codes.containsKey(item.key) || item.value.isEmpty) continue;
      if (codes[item.key]!.isEmpty) recovered.add(item.key);
      codes[item.key]!.addAll(item.value);
    }
    for (final row in timesheetPlannedRows(table)) {
      if (!codes.containsKey(row.date) || planned[row.date]?.isNotEmpty == true) continue;
      final candidates = timesheetPlannedRows(table).where((r) => r.date == row.date)
          .map((r) => (on: r.on, off: r.off)).toSet();
      if (candidates.length == 1) {
        planned[row.date] = candidates;
        recovered.add(row.date);
      }
    }
  }
  return recovered;
}

/// Accept a missing hours total only on ordinary two-clock rows.
void recoverOrdinaryClocks(Iterable<String> sources, Set<String> dates,
    Map<String, Set<({String on, String off})>> planned) {
  final missing = dates.where((d) => planned[d]?.isNotEmpty != true).toSet();
  final row = RegExp(r'\b(\d{2})/(\d{2})/(\d{4}|\d{2})\s*[=|:–-]?\s+'
      r'((?:[01]\d|2[0-3]):[0-5]\d)\s+((?:[01]\d|2[0-3]):[0-5]\d)'
      r'(?:\s+(\d{1,2}[.,]\d{2}))?\s*$');
  for (final source in sources) {
    for (final line in source.split('\n')) {
      final m = row.firstMatch(line);
      if (m == null || line.substring(0,m.start).contains('/')) continue;
      final year = m[3]!.length == 2 ? '20' + m[3]! : m[3]!;
      final date = [year,m[2]!,m[1]!].join('-');
      if (!missing.contains(date)) continue;
      final on = m[4]!, off = m[5]!;
      final minutes = timesheetDuration(on,off);
      if (minutes == 0 || (m[6] != null &&
          (double.parse(m[6]!.replaceAll(',','.'))*60-minutes).abs() > 1)) continue;
      planned.putIfAbsent(date, () => {}).add((on:on,off:off));
    }
  }
}
