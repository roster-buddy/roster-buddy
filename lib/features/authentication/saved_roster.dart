import 'offline_cards.dart';
import 'offline_edits.dart';
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/services/duty_resolver.dart';
import '../../core/widgets/roster_navigation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_access_service.dart';
import '../../core/models/duty.dart';
import '../../core/models/duty_type.dart';
import '../../core/models/roster_source.dart';
import 'network_stub.dart' if (dart.library.js_interop) 'network_web.dart';
export 'network_stub.dart' if (dart.library.js_interop) 'network_web.dart';

Map<String, Duty> decodeDuties(Map<String, dynamic> data) {
  final result = <String, Duty>{};
  for (final row in data['rows'] as List) {
    final date = row['date'] as String;
    final label = row['label'] as String? ?? '';
    result[date] = Duty(
      date: DateTime.parse(date),
      source: RosterSource.values.byName(row['source'] ?? 'baseRoster'),
      dutyType: DutyType.values.byName(row['type']),
      turnNumber: row.containsKey('turn') ? row['turn'] :
          (label.startsWith('Turn ') ? label.substring(5) : null),
      bookOn: row['on'], bookOff: row['off'],
      amendmentCode: row['code'], rosteredMinutes: row['minutes'],
      remarks: row['flags'], rawText: row['amended'] == true ? 'Amended Turn' : null,
    ).withBaseHoliday();
  }
  return result;
}

Future<bool> _saveOfflineRoster(String userId, bool Function() active) async {
  try {
    final client = Supabase.instance.client;
    final expiry = await const AppAccessService().subscriptionExpiry();
    final now = DateTime.now();
    if (!active()) return false;
    if ((expiry != null && !expiry.isAfter(now)) ||
        await const AppAccessService().currentStatus() != AppAccessStatus.approved) {
      if (active()) await (await SharedPreferences.getInstance()).remove('offline_roster_$userId');
      return false;
    }
    if (!active()) return false;
    final start = DateTime(now.year, now.month, -13);
    final end = DateTime(now.year, now.month + 3, 0);
    var duties = await DutyResolver().getResolvedDutiesForRange(start, end);
    Map<String,dynamic>? baseline;
    try {
      baseline = await editBaseline(userId, start, end);
    } on PostgrestException {
      // The saved roster is still useful when editing is unavailable.
    }
    if (baseline != null && active() &&
        await replayEdits(userId, duties, baseline, active)) {
      duties = await DutyResolver().getResolvedDutiesForRange(start, end);
      baseline = await editBaseline(userId, start, end);
    }
    final prefs = await SharedPreferences.getInstance();
    if (!active() || client.auth.currentUser?.id != userId) return false;
    return await prefs.setString('offline_roster_$userId', jsonEncode({
      'baseline': baseline,
      'checked': now.toIso8601String(),
      'expiry': expiry?.toIso8601String(),
      'rows': duties.entries.map((entry) => {
        'date': entry.key,
        'type': entry.value.dutyType.name,
        'turn': entry.value.turnNumber,
        'source': entry.value.source.name,
        'code': entry.value.amendmentCode,
        'minutes': entry.value.rosteredMinutes,
        'flags': [if (entry.value.specialism != null) entry.value.specialism!.label,
          if (entry.value.isRestDayWorking) '(RDW)'].join('\n'),
        'amended': entry.value.isAmendedTurn,
        'on': entry.value.bookOn,
        'off': entry.value.bookOff,
      }).toList()..sort((a,b) => (a['date'] as String).compareTo(b['date'] as String)),
    }));
  } on http.ClientException {
    rethrow;
  } on TimeoutException {
    rethrow;
  } on AuthRetryableFetchException {
    rethrow;
  } catch (_) {
    // An unsuccessful refresh must not replace the last complete snapshot.
    return false;
  }
}

Future<Map<String, dynamic>?> readOfflineRoster(String userId) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('offline_roster_$userId');
    if (raw == null) return null;
    final data = jsonDecode(raw) as Map<String, dynamic>;
    final checked = DateTime.parse(data['checked'] as String);
    final now = DateTime.now();
    final expiry = DateTime.tryParse(data['expiry'] as String? ?? '');
    if (now.isBefore(checked) || now.difference(checked) > const Duration(hours: 24) ||
        (expiry != null && !expiry.isAfter(now))) return null;
    decodeDuties(data);
    return data;
  } catch (_) { return null; }
}


bool networkFailure(Object error) => error is http.ClientException ||
    error is TimeoutException || error is AuthRetryableFetchException;

class RosterConnection {
  RosterConnection(this.changed, Map<String, dynamic>? saved) {
    if (saved != null) {
      offline = decodeDuties(saved);
      last = DateTime.parse(saved['checked']);
    }
  }

  final void Function() changed;
  final userId = Supabase.instance.client.auth.currentUser?.id;
  Map<String, Duty>? offline;
  DateTime? last;
  Timer? _timer;
  List<String> pending = [];
  bool cardsIncomplete = false;
  void Function()? _stop;
  int _epoch = 0;
  bool _busy = false;
  bool _disposed = false;
  bool get active => !_disposed && userId != null &&
      Supabase.instance.client.auth.currentUser?.id == userId;

  void start() {
    if (!active) return;
    _stop = watchNetwork(check);
    _timer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (offline != null || last == null ||
          DateTime.now().difference(last!) >= const Duration(seconds: 55)) {
        check();
      }
    });
    check();
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _stop?.call();
  }

  void failed(Object error) {
    if (active && offline == null && networkFailure(error)) _fallback();
  }

  Future<void> _fallback() async {
    final token = ++_epoch;
    _busy = false;
    final data = await readOfflineRoster(userId!);
    if (!active || token != _epoch) return;
    final first = offline == null;
    offline = data == null ? <String, Duty>{} : decodeDuties(data);
    if (data != null) last = DateTime.parse(data['checked']);
    rosterSyncStatus.value = (checking: false, ok: false, last: last);
    if (first || data == null) changed();
  }

  Future<void> check() async {
    if (!active) return;
    if (!networkAvailable()) return _fallback();
    if (_busy) return;
    _busy = true;
    final token = ++_epoch;
    bool current() => active && token == _epoch;
    rosterSyncStatus.value = (checking: true, ok: false, last: last);
    try {
      final ok = await _saveOfflineRoster(userId!, current)
          .timeout(const Duration(seconds: 20));
      if (!current()) return;
      if (!ok) {
        await _fallback();
        return;
      }
      final prefs = await SharedPreferences.getInstance();
      final data = await readOfflineRoster(userId!);
      if (!current()) return;
      if (data == null) {
        await _fallback();
        return;
      }
      final next = prefs.getKeys().where((k) => k.startsWith('pending_${userId}_')).toList();
      final refresh = pending.join() != next.join() || offline != null;
      pending = next;
      last = DateTime.parse(data['checked']);
      if (refresh) {
        offline = null;
        changed();
      }
      var complete = false;
      try {
        complete = await cacheCards(userId!, decodeDuties(data), current)
            .timeout(const Duration(seconds: 65));
      } catch (_) { complete = false; }
      if (!current()) return;
      if (cardsIncomplete == complete) {
        cardsIncomplete = !complete;
        changed();
      }
      rosterSyncStatus.value = (checking: false, ok: true, last: last);
    } catch (_) {
      if (current()) await _fallback();
    } finally {
      if (current()) {
        _busy = false;
        _epoch++;
      }
    }
  }
}
