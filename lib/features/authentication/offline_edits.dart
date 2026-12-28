import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/models/duty.dart';
import '../../core/services/manual_duty_service.dart';
import 'offline_cards.dart';

String queueKey(String uid, String date, String type) => 'pending_${uid}_${date}_$type';

bool validTime(String text) => RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(text);

Future<Map<String, dynamic>> editBaseline(String uid, DateTime start, DateTime end) async {
  final db = Supabase.instance.client;
  final notes = await db.from('personal_day_notes').select('note_date,note,updated_at')
      .eq('user_id', uid).gte('note_date', localDay(start)).lte('note_date', localDay(end));
  final times = await db.from('manual_duties').select('duty_date,updated_at')
      .eq('user_id', uid).eq('manual_change_type', 'edited_times')
      .gte('duty_date', localDay(start)).lte('duty_date', localDay(end));
  return {
    for (final note in notes) 'note_${note['note_date']}': note,
    for (final time in times) 'time_${time['duty_date']}': time,
  };
}

Future<bool> replayEdits(String uid, Map<String, Duty> duties, Map<String,dynamic> baseline,
    bool Function() active) async {
  final prefs = await SharedPreferences.getInstance();
  final db = Supabase.instance.client;
  var wrote = false;
  for (final key in prefs.getKeys().where((k) => k.startsWith('pending_${uid}_')).toList()) {
    if (!active()) break;
    final raw = prefs.getString(key);
    if (raw == null) continue;
    final edit = jsonDecode(raw) as Map<String,dynamic>;
    final day = edit['day'] as String;
    final kind = edit['kind'] as String;
    final row = baseline['${kind}_$day'];
    final version = edit['version'] as String;
    final duty = duties[day];
    final alreadySaved = kind == 'note'
        ? (row?['note'] ?? '') == edit['note']
        : duty != null && duty.bookOn == edit['on'] && duty.bookOff == edit['off'] &&
            duty.turnNumber == edit['turn'];
    if (!alreadySaved) {
      if ((row?['updated_at'] ?? '') != version ||
          (kind == 'time' && (duty == null || dutySignature(duty) != edit['signature']))) continue;
      try {
        if (kind == 'time') {
          await ManualDutyService().saveEditedDuty(date: duty!.date,
            turnNumber: duty.turnNumber ?? '', bookOn: edit['on'], bookOff: edit['off'],
            remarks: duty.remarks ?? '', originalDuty: duty,
            expectedVersion: version, expectedUser: uid);
        } else {
          final values = {'user_id': uid, 'note_date': day, 'note': edit['note'],
            'updated_at': DateTime.now().toUtc().toIso8601String()};
          final table = db.from('personal_day_notes');
          if (version.isEmpty) {
            await table.insert(values);
          } else {
            final query = edit['note'] == '' ? table.delete() : table.update(values);
            final changed = await query.eq('user_id', uid).eq('note_date', day)
                .eq('updated_at', version).select('note_date');
            if (changed.isEmpty) continue;
          }
        }
        wrote = true;
      } on PostgrestException {
        continue;
      } on ManualDutyException {
        continue;
      }
    }
    if (active() && prefs.getString(key) == raw) await prefs.remove(key);
  }
  return wrote;
}
