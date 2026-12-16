import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:roster_buddy/core/services/job_card_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Map<String, dynamic> _card(String turn, {
  String on = '15:35:00', String off = '00:13:00',
  String day = 'SUN', String plan = 'ltp',
}) => {
  'id': 'card-$turn', 'document_id': 'doc-$turn', 'turn_number': turn,
  'original_turn_code': 'WO$turn', 'day_code': day, 'plan_type': plan,
  'valid_from': '2026-12-13', 'valid_to': '2027-05-09',
  'book_on': on, 'book_off': off, 'rostered_minutes': 518,
  'page_number': int.tryParse(turn), 'raw_text': '', 'instructions': [],
};

void main() {
  late SupabaseClient client;
  late JobCardService service;
  late List<Map<String, dynamic>> cards;
  late String? turnFilter;

  setUp(() {
    cards = [];
    turnFilter = null;
    client = SupabaseClient('https://fixture.example.test', 'fixture-key',
      httpClient: MockClient((request) async {
        List<Map<String, dynamic>> result;
        if (request.url.path.endsWith('/job_cards')) {
          turnFilter = request.url.queryParameters['turn_number'];
          result = cards;
        } else {
          final id = request.url.queryParameters['id']!.substring(3);
          result = [
            {'id': id, 'storage_path': '$id.pdf', 'original_filename': '$id.pdf'},
          ];
        }
        return http.Response(jsonEncode(result), 200, request: request,
            headers: {'content-type': 'application/json'});
      }), authOptions: const AuthClientOptions(autoRefreshToken: false));
    service = JobCardService(supabase: client);
  });
  tearDown(() => client.dispose());

  for (var turn = 1; turn <= 10; turn++) {
    test('Sunday roster turn ${100 + turn} opens matching WO$turn', () async {
      cards = [_card('$turn')];
      final match = await service.findMatchingJobCard(
        turnNumber: '${100 + turn}', dutyDate: DateTime(2027, 1, 10),
        bookOn: '15:35', bookOff: '00:13',
      );
      expect(match?.jobCard.turnNumber, '$turn');
      expect(match?.documentId, 'doc-$turn');
      final queriedTurns = RegExp(r'\d+').allMatches(turnFilter!)
          .map((match) => match.group(0)).toList();
      expect(queriedTurns, ['${100 + turn}', '$turn']);
    });
  }
  test('preserves an exact Sunday turn ahead of the alias', () async {
    cards = [_card('7'), _card('107')];
    final match = await service.findMatchingJobCard(
      turnNumber: '107', dutyDate: DateTime(2027, 1, 10),
      bookOn: '15:35', bookOff: '00:13',
    );
    expect(match?.jobCard.turnNumber, '107');
  });
  test('never aliases a weekday or missing roster times', () async {
    cards = [_card('7', day: 'SX')];
    expect(await service.findMatchingJobCard(
      turnNumber: '107', dutyDate: DateTime(2027, 1, 11),
      bookOn: '15:35', bookOff: '00:13',
    ), isNull);
    cards = [_card('7')];
    expect(await service.findMatchingJobCard(
      turnNumber: '107', dutyDate: DateTime(2027, 1, 10),
    ), isNull);
  });
  test('requires time, weekday, validity and amended plan to match', () async {
    cards = [_card('10', on: '17:59:00', off: '23:40:00')];
    expect(await service.findMatchingJobCard(
      turnNumber: '110', dutyDate: DateTime(2027, 1, 10),
      bookOn: '17:59', bookOff: '23:49',
    ), isNull);
    cards = [_card('7', day: 'SX')];
    expect(await service.findMatchingJobCard(
      turnNumber: '107', dutyDate: DateTime(2027, 1, 10),
      bookOn: '15:35', bookOff: '00:13',
    ), isNull);
    cards = [_card('7')];
    expect(await service.findMatchingJobCard(
      turnNumber: '107', dutyDate: DateTime(2027, 5, 16),
      bookOn: '15:35', bookOff: '00:13',
    ), isNull);
    expect(await service.findMatchingJobCard(
      turnNumber: '107', dutyDate: DateTime(2027, 1, 10),
      bookOn: '15:35', bookOff: '00:13', amendedTurn: true,
    ), isNull);
  });
}
