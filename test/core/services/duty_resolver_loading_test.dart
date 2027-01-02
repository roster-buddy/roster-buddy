import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:roster_buddy/core/services/duty_resolver.dart';
import 'package:roster_buddy/core/models/duty.dart';
import 'package:roster_buddy/features/pay/roster_pay.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('range reads start concurrently and still resolve the correct driver', () async {
    const owner = '00000000-0000-4000-8000-000000000001';
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final release = Completer<void>();
    var reads = 0;
    server.listen((request) async {
      try {
        Object result;
        if (request.uri.path == '/auth/v1/token') {
          final payload = base64Url.encode(utf8.encode(jsonEncode({'sub': owner, 'exp': 4102444800}))).replaceAll('=', '');
          result = {
            'access_token': 'eyJhbGciOiJIUzI1NiJ9.$payload.signature',
            'refresh_token': 'fixture-refresh', 'token_type': 'bearer', 'expires_in': 3600,
            'user': {'id': owner, 'aud': 'authenticated', 'role': 'authenticated',
              'email': 'fixture@example.test', 'app_metadata': {}, 'user_metadata': {},
              'created_at': '2026-01-01T00:00:00Z'},
          };
        } else if (request.uri.path.endsWith('driver_profiles')) {
          final profile = {'payroll_number': '21910', 'roster_number': '3524',
            'driver_number': '3167', 'permanently_unavailable_sundays': true};
          result = request.headers.value('accept')?.contains('vnd.pgrst.object') == true
              ? profile : [profile];
        } else {
          reads++;
          // A serial loader cannot reach this barrier; parallel reads can.
          if (reads >= 6 && !release.isCompleted) release.complete();
          await release.future;
          final path = request.uri.path;
          final document = request.uri.queryParameters['document_id'];
          result = path.endsWith('base_rosters') ? [
            {'document_id': 'next', 'commencement_date': '2026-11-29'},
            {'document_id': 'current', 'commencement_date': '2026-11-15'},
          ] : path.endsWith('roster_documents') ? [
            {'id': 'current'}, {'id': 'next'},
          ] : document == 'eq.current' ? [
            {'duty_date': '2026-11-18', 'source': 'base_roster', 'duty_type': 'working',
              'turn_number': '221', 'driver_number': '3524'},
          ] : document == 'eq.next' ? [
            {'duty_date': '2026-11-30', 'source': 'base_roster', 'duty_type': 'rest_day',
              'driver_number': '3524'},
            {'duty_date': '2026-12-01', 'source': 'base_roster', 'duty_type': 'working',
              'turn_number': 'Sp', 'driver_number': '3524', 'rostered_minutes': 525},
            {'duty_date': '2026-12-02', 'source': 'base_roster', 'duty_type': 'working',
              'turn_number': '225', 'driver_number': '3524'},
          ] : path.endsWith('manual_duties') ? [
            {'duty_date': '2026-11-30', 'duty_type': 'working', 'display_source': 'base',
              'manual_change_type': 'manual_change', 'book_on': '12:30', 'book_off': '21:15',
              'rostered_minutes': 525, 'remarks': 'Imported from roster photo'},
            {'duty_date': '2026-12-01', 'duty_type': 'working', 'display_source': 'base',
              'manual_change_type': 'manual_change', 'book_on': '13:37', 'book_off': '23:11'},
            {'duty_date': '2026-12-02', 'duty_type': 'rest_day', 'display_source': 'base'},
            {'duty_date': '2026-12-03', 'duty_type': 'rest_day'},
            {'duty_date': '2026-12-04', 'duty_type': 'rest_day',
              'manual_change_type': 'manual_change', 'remarks': 'Agreed Rest Day moved from 2026-12-03'},
            {'duty_date': '2026-12-05', 'duty_type': 'rest_day',
              'manual_change_type': 'manual_change', 'remarks': 'Mutual swap – duty swapped away'},
          ] : path.endsWith('roster_history_hidden_entries') ? [
            {'entry_key': 'sheet:bad-copy:2026-11-25'},
          ] : path.endsWith('document_duties') ? [
            {'duty_date': '2026-11-30', 'source': '48_hour', 'duty_type': 'working',
              'turn_number': '2210', 'payroll_number': '21910', 'book_on': '13:59', 'book_off': '23:25'},
            {'duty_date': '2026-12-02', 'source': '48_hour', 'duty_type': 'working',
              'turn_number': '209', 'payroll_number': '21910', 'book_on': '13:37', 'book_off': '23:11'},
            {'id': 'bad-copy', 'duty_date': '2026-11-25', 'source': '48_hour', 'duty_type': 'working',
              'turn_number': '997', 'payroll_number': '21910', 'book_on': '04:01', 'book_off': '12:58'},
            {'id': 'good-copy', 'document_id': 'good-original-sheet', 'duty_date': '2026-11-25', 'source': '48_hour', 'duty_type': 'working',
              'turn_number': '204', 'payroll_number': '21910', 'book_on': '04:25', 'book_off': '12:58'},
            {'duty_date': '2026-11-25', 'source': '48_hour', 'duty_type': 'working',
              'turn_number': '999', 'payroll_number': 'other-driver'},
          ] : [];
        }
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(result));
      } finally { await request.response.close(); }
    });
    final client = SupabaseClient('http://127.0.0.1:${server.port}', 'fixture-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false));
    try {
      await client.auth.signInWithPassword(email: 'fixture@example.test', password: 'fixture');
      final baselineTypes = <String, String>{};
      Map<String, Duty> baselines = {};
      Map<String, Duty> allocations = {};
      String? spareTurn;
      int? spareMinutes;
      final result = await DutyResolver(supabase: client)
          .getResolvedDutiesForRange(DateTime(2026, 11, 23), DateTime(2026, 12, 9),
            onRosterVersions: (base, allocated) {
              baselines = base;
              allocations = allocated;
              spareTurn = base['2026-12-01']?.turnNumber;
              spareMinutes = base['2026-12-01']?.rosteredMinutes;
              baselineTypes.addAll(base.map((date, duty) => MapEntry(date, duty.dutyType.name)));
            })
          .timeout(const Duration(seconds: 8));
      expect(reads, 12);
      expect(spareTurn, 'Sp');
      expect(spareMinutes, 525);
      expect(baselineTypes['2026-11-30'], 'working');
      final rates = PayRates(DateTime.utc(2026, 10, 4), '1257L',
          [70000, 622, 650, 57.71, 0, 0, 0, 0]);
      final monday = calculatePayTurn(result['2026-11-30']!,
          baselines['2026-11-30'], allocations['2026-11-30'], rates);
      expect(monday.restDay, isFalse);
      expect(monday.flatPay, 0);
      expect(monday.overtimeMinutes, 0);
      final wednesday = calculatePayTurn(result['2026-12-02']!,
          baselines['2026-12-02'], allocations['2026-12-02'], rates);
      expect(wednesday.restDay, isTrue);
      expect(wednesday.flatPay, 622);
      expect(baselineTypes['2026-12-02'], 'restDay');
      expect(baselineTypes['2026-12-04'], 'restDay');
      expect(baselineTypes['2026-12-05'], 'restDay');
      expect(result['2026-12-02']?.turnNumber, '209');
      expect(result['2026-12-03']?.dutyType.name, 'restDay');
      expect(result['2026-12-09']?.turnNumber, '225');
      expect(result['2026-12-09']?.isRouteRefresh, isTrue);
      expect(result['2026-11-25']?.turnNumber, '204');
      expect(result['2026-11-25']?.bookOn, '04:25');
      expect(allocations['2026-11-25']?.historyKey, 'sheet:good-copy:2026-11-25');
      expect(allocations['2026-11-25']?.sourceDocumentId, 'good-original-sheet');
      expect(allocations['2026-11-25']?.copyWith().sourceDocumentId, 'good-original-sheet');

      // The weekly Tue/Wed turns fall on Christmas and Boxing Day in 2029.
      // Check the projected dates, the pay baseline and the following cycle.
      final resolver = DutyResolver(supabase: client);
      final winter = await resolver.getResolvedDutiesForRange(
        DateTime(2029, 12, 25), DateTime(2030, 1, 2),
        onRosterVersions: (base, allocated) { baselines = base; },
      );
      for (final day in [25, 26]) {
        final key = '2029-12-$day';
        expect(winter[key]?.dutyType.name, 'publicHoliday');
        expect(baselines[key]?.dutyType.name, 'publicHoliday');
        expect(baselines[key]?.rosteredMinutes, isNull);
      }
      expect(winter['2030-01-01']?.turnNumber, 'Sp');
      expect(winter['2030-01-02']?.turnNumber, '225');
    } finally {
      if (!release.isCompleted) release.complete();
      await client.dispose();
      await server.close(force: true);
    }
  });
}
