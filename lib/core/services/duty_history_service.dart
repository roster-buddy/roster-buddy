import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/duty.dart';
import '../models/duty_type.dart';
import '../models/roster_source.dart';
import 'roster_history_visibility.dart';

class DutyHistoryService {
  final SupabaseClient _client = Supabase.instance.client;

  Future<List<Duty>> load(DateTime date, Future<List<Duty>> resolved) async {
    final current = await resolved;
    final user = _client.auth.currentUser;
    if (user == null) return current;
    final key = RosterHistoryVisibility.dateKey(date);
    final manual = await _client.from('manual_duties').select().eq('user_id', user.id).eq('duty_date', key).order('updated_at', ascending: false);
    final archived = await _client.from('manual_duty_history').select('id, snapshot').eq('user_id', user.id).eq('duty_date', key).order('archived_at', ascending: false);
    final hidden = await RosterHistoryVisibility(_client).load(
      userId: user.id, start: date, end: date,
    );
    final result = <Duty>[...current];
    final versions = current.map((duty) => duty.historyKey).whereType<String>().toSet();
    for (final row in [
      ...manual,
      for (final archive in archived)
        if (archive['snapshot'] is Map)
          {
            ...Map<String, dynamic>.from(archive['snapshot'] as Map),
            '_archive_id': archive['id'],
          },
    ]) {
      final version = RosterHistoryVisibility.manualVersionKey(row, date) ??
          RosterHistoryVisibility.recordKey('archive', row['_archive_id'], date);
      if (version == null || versions.add(version)) {
        result.add(_duty(date, row, historyKey: version));
      }
      if (row['original_duty_type'] != null) {
        result.add(_duty(date, {
          'source': row['original_source'], 'duty_type': row['original_duty_type'], 'turn_number': row['original_turn_number'],
          'book_on': row['original_book_on'], 'book_off': row['original_book_off'],
          'remarks': 'Previous entry preserved with manual change',
        }, historyKey: version == null ? null : 'prior:$version'));
      }
    }
    return visibleCards(result, hidden);
  }

  Future<void> hideEntry(Duty duty) =>
      RosterHistoryVisibility(_client).hide(duty);

  /// Existing lookalike personal snapshots form a single card, but distinct
  /// uploaded versions always keep their own identity, even if they look alike.
  static List<Duty> visibleCards(Iterable<Duty> duties, Set<String> hidden) {
    final cards = <Object, Duty>{};
    for (final duty in duties) {
      if (!RosterHistoryVisibility.isVisible(duty, hidden)) continue;
      final key = duty.historyKey;
      final personal = key != null && (
          key.startsWith('manual:') || key.startsWith('archive:') || key.startsWith('prior:'));
      final identity = personal
          ? (duty.source, duty.dutyType, duty.turnNumber, duty.bookOn,
              duty.bookOff, duty.remarks, duty.amendmentCode)
          : key ?? duty;
      final first = cards[identity];
      cards[identity] = first == null || key == null || key == first.historyKey
          ? first ?? duty
          : first.copyWith(historyAliasKeys: [...first.historyAliasKeys, key]);
    }
    return cards.values.toList();
  }

  Duty _duty(DateTime date, Map<String, dynamic> row, {String? historyKey}) {
    String? time(dynamic value) {
      final raw = value?.toString();
      return raw != null && raw.length >= 5 ? raw.substring(0, 5) : raw;
    }
    const types = {
      'working': DutyType.working, 'training': DutyType.training, 'medical': DutyType.medical,
      'rest_day': DutyType.restDay, 'annual_leave': DutyType.annualLeave, 'sick': DutyType.sick,
      'public_holiday': DutyType.publicHoliday, 'unavailable': DutyType.unavailable,
    };
    final sources = {'base_roster': RosterSource.baseRoster, '10_day': RosterSource.tenDay, '7_day': RosterSource.sevenDay, '48_hour': RosterSource.fortyEightHour, 'annual_leave': RosterSource.annualLeave};
    final source = row['display_source'] == 'base' && row['duty_type'] != 'annual_leave'
      ? RosterSource.baseRoster
      : sources[row['source']] ?? RosterSource.values.where((s) => s.name == row['source']).firstOrNull ?? RosterSource.manual;
    return Duty(date: date, source: source, historyKey: historyKey,
      dutyType: types[row['duty_type']] ?? DutyType.unknown,
      turnNumber: row['turn_number']?.toString(), bookOn: time(row['book_on']),
      bookOff: time(row['book_off']), rosteredMinutes: row['rostered_minutes'] as int?,
      remarks: row['remarks']?.toString());
  }

  Future<void> revert(Duty selected, Duty current) async {
    final user = _client.auth.currentUser;
    if (user == null) throw StateError('Sign in required');
    await _client.from('manual_duties').upsert({
      'user_id': user.id,
      ...restorationPayload(selected, current),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }, onConflict: 'user_id,duty_date,manual_change_type');
  }

  static Map<String, dynamic> restorationPayload(Duty selected, Duty current) {
    const types = {
      DutyType.restDay: 'rest_day', DutyType.annualLeave: 'annual_leave',
      DutyType.publicHoliday: 'public_holiday',
    };
    return {
      'duty_date': selected.date.toIso8601String().substring(0,10),
      'manual_change_type': 'manual_change',
      'duty_type': types[selected.dutyType] ?? selected.dutyType.name,
      'turn_number': selected.turnNumber, 'book_on': selected.bookOn, 'book_off': selected.bookOff,
      'rostered_minutes': selected.rosteredMinutes,
      'remarks': 'Reverted to ${selected.source.name} entry${selected.remarks == null ? '' : ': ${selected.remarks}'}',
      'original_source': current.source.name,
      'original_duty_type': types[current.dutyType] ?? current.dutyType.name,
      'original_turn_number': current.turnNumber, 'original_book_on': current.bookOn,
      'original_book_off': current.bookOff,
    };
  }
}
