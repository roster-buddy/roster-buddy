import 'package:flutter_test/flutter_test.dart';
import 'package:roster_buddy/core/models/document_type.dart';
import 'package:roster_buddy/core/models/parse_result.dart';
import 'package:roster_buddy/core/models/job_card.dart';
import 'package:roster_buddy/core/services/document_date_index.dart';

void main() {
  test('job cards index only applicable weekdays, not every validity date', () {
    JobCard card(String code) => JobCard(
      turnNumber: '206', originalTurnCode: 'WO206', dayCode: code,
      planType: JobCardPlanType.ltp, validFrom: DateTime(2026, 12, 13),
      validTo: DateTime(2026, 12, 21), bookOn: '05:10', bookOff: '13:59',
      rosteredMinutes: 529, rawText: '',
    );
    List<String> index(String code) => DocumentDateIndex.forResult(ParseResult(
      documentType: DocumentType.jobCard,
      identifiedDates: [DateTime(2026, 12, 13), DateTime(2026, 12, 21)],
      jobCards: [card(code)],
    ));
    expect(index('SX'), ['2026-12-14', '2026-12-15', '2026-12-16',
      '2026-12-17', '2026-12-18', '2026-12-21']);
    expect(index('SO'), ['2026-12-19']);
    expect(index('SUN'), ['2026-12-13', '2026-12-20']);
    expect(index('MO'), ['2026-12-14', '2026-12-21']);
  });

  test('dated sheet is indexed even without a personal shift and survives review copies', () {
    final dates = DocumentDateIndex.fromText([
      'Report for Thursday 05/11/26 in All Links',
      'Report for Thursday 05/11/2026 in All Links',
      'Report for 31/02/2026',
    ]);
    final result = ParseResult(documentType: DocumentType.sevenDayAmendment, identifiedDates: dates);
    expect(DocumentDateIndex.forResult(result.copyWith(ownRecordCount: 0)), ['2026-11-05']);
  });
  test('unknown dates are not guessed', () {
    expect(DocumentDateIndex.fromText(['7 DAY SHEET']), isEmpty);
    expect(DocumentDateIndex.forResult(null), isEmpty);
  });
}
