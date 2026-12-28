import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'timesheet_overtime_rows.dart';

typedef PlannedTimes = ({String on, String off});

/// Only parsed attendance and planned-time fields are retained, never the
/// full OCR document. Each driver's outstanding evidence is kept separately.
class TimesheetDayEvidence {
  const TimesheetDayEvidence(this.rows, this.planned, [this.codes = const <String>{}]);
  final Set<String> codes;
  final List<TimesheetAttendanceRow> rows;
  final Set<PlannedTimes> planned;

  Map<String, dynamic> toJson() => {
    'rows': [for (final row in rows) [row.date, row.plannedOn, row.plannedOff,
      row.workedOn, row.workedOff, row.type]],
    'codes': codes.toList()..sort(),
    'planned': [for (final times in planned) [times.on, times.off]],
  };

  factory TimesheetDayEvidence.fromJson(Map<String, dynamic> json) =>
      TimesheetDayEvidence(
        [for (final row in json['rows'] as List<dynamic>)
          (date: row[0] as String, plannedOn: row[1] as String,
          plannedOff: row[2] as String, workedOn: row[3] as String,
          workedOff: row[4] as String, type: row[5] as String)],
        {for (final times in json['planned'] as List<dynamic>)
          (on: times[0] as String, off: times[1] as String)},
        (json['codes'] as List<dynamic>?)?.cast<String>().toSet() ?? <String>{},
      );
}

class TimesheetEvidenceStore {
  TimesheetEvidenceStore(this.userId, {SharedPreferencesAsync? preferences})
      : _prefs = preferences ?? SharedPreferencesAsync();
  final String userId;
  final SharedPreferencesAsync _prefs;
  String get _key => 'pay.$userId.timesheet-evidence-v1';

  Future<Map<String, TimesheetDayEvidence>> load() async {
    final raw = await _prefs.getString(_key);
    if (raw == null) return {};
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    return decoded.map((date, evidence) => MapEntry(date,
        TimesheetDayEvidence.fromJson(Map<String, dynamic>.from(evidence as Map))));
  }

  Future<void> _write(Map<String, TimesheetDayEvidence> data) =>
      _prefs.setString(_key, jsonEncode(data.map((key, value) =>
          MapEntry(key, value.toJson()))));

  // Serialize read-modify-write operations between the upload, Pay Calculator
  // and Notifications in the same app instance.
  static Future<void> _tail = Future<void>.value();
  Future<void> _update(void Function(Map<String, TimesheetDayEvidence>) change) {
    final next = _tail.then((_) async {
      final data = await load();
      change(data);
      await _write(data);
    });
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  /// A new sheet replaces evidence only for dates it actually contains.
  Future<void> merge(Map<String, TimesheetDayEvidence> incoming) async {
    if (incoming.isEmpty) return;
    await _update((current) => current.addAll(incoming));
  }

  /// Do not remove a newer upload that arrived while an older comparison ran.
  Future<void> removeVerified(Map<String, TimesheetDayEvidence> checked,
      Set<String> resolved) async {
    if (resolved.isEmpty) return;
    await _update((current) {
      for (final date in resolved) {
        final original = checked[date];
        final latest = current[date];
        if (original != null && latest != null &&
            jsonEncode(original.toJson()) == jsonEncode(latest.toJson())) {
          current.remove(date);
        }
      }
    });
  }
}
