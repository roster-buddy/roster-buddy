import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/duty.dart';

/// Per-account exclusions. Source records remain intact for all drivers.
class RosterHistoryVisibility {
  RosterHistoryVisibility(this._client);

  final SupabaseClient _client;
  static const _table = 'roster_history_hidden_entries';

  static String dateKey(DateTime date) =>
      DateTime(date.year, date.month, date.day).toIso8601String().split('T').first;

  static String? recordKey(String kind, Object? id, DateTime date) =>
      id == null ? null : '$kind:$id:${dateKey(date)}';

  /// A manual row is updated in place. Hide only the exact version selected.
  static String? manualVersionKey(Map<String, dynamic> row, DateTime date) {
    final key = recordKey('manual', row['id'], date);
    if (key == null) return null;
    final rawVersion = row['updated_at']?.toString() ?? '';
    final version = DateTime.tryParse(rawVersion)?.toUtc().toIso8601String();
    return '$key:${version ?? rawVersion}';
  }

  static bool isVisible(Duty duty, Set<String> hidden) =>
      duty.historyKey == null || !hidden.contains(duty.historyKey);

  Future<Set<String>> load({
    required String userId,
    required DateTime start,
    required DateTime end,
  }) async {
    const pageSize = 500;
    final hidden = <String>{};
    try {
      for (var offset = 0;; offset += pageSize) {
        final rows = await _client
            .from(_table)
            .select('entry_key')
            .eq('user_id', userId)
            .gte('duty_date', dateKey(start))
            .lte('duty_date', dateKey(end))
            .order('duty_date')
            .order('entry_key')
            .range(offset, offset + pageSize - 1);
        hidden.addAll(rows.map((row) => row['entry_key'] as String));
        if (rows.length < pageSize) return hidden;
      }
    } on PostgrestException catch (error) {
      // An older deployment still supports roster reads. Writes fail loudly
      // until the schema migration is installed.
      if (error.code == 'PGRST205' || error.code == '42P01') return {};
      rethrow;
    }
  }

  Future<void> hide(Duty duty) async {
    final user = _client.auth.currentUser;
    if (user == null) throw StateError('Sign in required');
    final key = duty.historyKey;
    if (key == null) throw StateError('This roster entry cannot be removed.');
    await _client.from(_table).upsert([
      for (final entryKey in {key, ...duty.historyAliasKeys})
        {
          'user_id': user.id,
          'duty_date': dateKey(duty.date),
          'entry_key': entryKey,
        },
    ], onConflict: 'user_id,duty_date,entry_key', ignoreDuplicates: true);
  }
}
