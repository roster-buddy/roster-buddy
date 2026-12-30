import 'package:flutter_test/flutter_test.dart';
import 'package:roster_buddy/core/models/document_type.dart';
import 'package:roster_buddy/core/models/duty.dart';
import 'package:roster_buddy/core/models/job_card.dart';
import 'package:roster_buddy/core/parser/daily_amendment_parser.dart';
import 'package:roster_buddy/core/services/job_card_service.dart';
import 'package:roster_buddy/features/smart_scan/daily_scan_text.dart';
import 'package:roster_buddy/features/smart_scan/smart_scan_result.dart';

void main() {
  const date = 'Report for Wednesday 06/01/27 in All Links';
  const row = 'Example 1234 WOD 204 04 : 56 12 : 58 8.02';
  const other = 'A Example 1234 WOD 204 04:56 12:58 8.02 Amended Turn';
  const type = DocumentType.sevenDayAmendment;

  Future<Duty> scan(String retry) async {
    final pages = await DailyScanText.bestPages([
      SmartScanResult(
        fullText: '$date\n$row',
        alternateText: retry,
        lines: const [],
      ),
    ], type);
    final parsed = await DailyAmendmentParser(documentType: type)
        .parse(pageText: pages);
    return parsed.duties.single;
  }

  test('an intact shift recovers its own right-hand remark and requires STP', () async {
    final duty = await scan('$date\n$other');
    expect(duty.isAmendedTurn, isTrue);
    expect(duty.bookOn, '04:56');
    expect(duty.bookOff, '12:58');
    expect(duty.turnNumber, '204');
    expect(matchesDutyPlan(JobCardPlanType.ltp, duty.isAmendedTurn), isFalse);
    expect(matchesDutyPlan(JobCardPlanType.stp, duty.isAmendedTurn), isTrue);
    expect(Duty.hasAmendedMarker('AMENDEDTURN'), isTrue);
  });

  test('an amendment cannot cross dates, drivers, depots, turns or times', () async {
    for (final retry in [
      '$date\n$other'.replaceFirst('06/01', '07/01'),
      '$date\n$other'.replaceFirst('1234', '5678'),
      '$date\n$other'.replaceFirst('Example', 'Another'),
      '$date\n$other'.replaceFirst('WOD', 'XYZ'),
      '$date\n$other'.replaceFirst('204', '203'),
      '$date\n$other'.replaceFirst('04:56', '04:55'),
      '$date\n$row',
    ]) {
      expect((await scan(retry)).isAmendedTurn, isFalse, reason: retry);
    }
  });
}
