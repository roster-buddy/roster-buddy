import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:roster_buddy/features/authentication/saved_roster.dart';

void main() {
  test('offline calendar clears old Christmas BASE times but keeps a later sheet', () {
    final duties = decodeDuties({'rows': [
      {'date': '2028-12-25', 'turn': 'Sp', 'type': 'working',
       'source': 'baseRoster', 'on': '16:30', 'off': '01:15'},
      {'date': '2028-12-26', 'turn': '216', 'type': 'working',
       'source': 'fortyEightHour', 'on': '18:25', 'off': '01:31'},
    ]});
    expect(duties['2028-12-25']?.baseHolidayName, 'Christmas Day');
    expect(duties['2028-12-25']?.bookOn, isNull);
    expect(duties['2028-12-26']?.turnNumber, '216');
    expect(duties['2028-12-26']?.bookOn, '18:25');
  });

  test('saved duties preserve turn, source and times and support older rows', () {
    final duties = decodeDuties({'rows': [
      {'date': '2026-12-28', 'turn': '211', 'type': 'working',
       'source': 'sevenDay', 'on': '07:15', 'off': '16:10'},
      {'date': '2026-12-29', 'label': 'Turn 212', 'type': 'working'},
    ]});
    expect(duties.values.first.source.name, 'sevenDay');
    expect(duties.values.first.bookOn, '07:15');
    expect(duties.values.first.bookOff, '16:10');
    expect(duties.values.last.turnNumber, '212');
  });

  test('only valid snapshots for the current user can be read', () async {
    final now = DateTime.now();
    final old = now.subtract(const Duration(hours: 25));
    String snapshot(DateTime checked, [DateTime? expiry]) => jsonEncode({
      'checked': checked.toIso8601String(), 'expiry': expiry?.toIso8601String(), 'rows': [],
    });
    SharedPreferences.setMockInitialValues({
      'offline_roster_a': snapshot(now),
      'offline_roster_b': snapshot(old),
      'offline_roster_c': snapshot(now, old),
      'offline_roster_d': 'invalid',
    });
    expect(await readOfflineRoster('a'), isNotNull);
    for (final id in ['b', 'c', 'd', 'missing']) {
      expect(await readOfflineRoster(id), isNull);
    }
  });
}
