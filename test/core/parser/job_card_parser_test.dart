import 'package:flutter_test/flutter_test.dart';
import 'package:roster_buddy/core/models/document_type.dart';
import 'package:roster_buddy/core/models/job_card.dart';
import 'package:roster_buddy/core/parser/job_card_parser.dart';

void main() {
  group('JobCardParser', () {
    test('recognises Job Card text', () {
      const JobCardParser parser = JobCardParser();

      expect(
        parser.canParse(<String>[
          'JOB CARD\nWO201\nDAY CODE SX\nBOOK ON 06:00\nBOOK OFF 14:00',
        ]),
        isTrue,
      );
    });

    test('extracts a weekday LTP Job Card', () async {
      const JobCardParser parser = JobCardParser();

      final result = await parser.parse(
        pageText: <String>[
          '''
JOB CARD
WO201
DAY CODE: SX
LTP
VALID FROM 01/05/2026 TO 12/12/2026
BOOK ON 06:00
BOOK OFF 14:00
ROSTERED HOURS 08:00
Prepare train at Birmingham New Street
Work 1A01 to London Euston
Meal break
''',
        ],
      );

      expect(result.documentType, DocumentType.jobCard);
      expect(result.hasBlockingWarnings, isFalse);
      expect(result.jobCards, hasLength(1));

      final JobCard card = result.jobCards.single;

      expect(card.turnNumber, '201');
      expect(card.originalTurnCode, 'WO201');
      expect(card.dayCode, 'SX');
      expect(card.planType, JobCardPlanType.ltp);
      expect(card.validFrom, DateTime(2026, 5, 1));
      expect(card.validTo, DateTime(2026, 12, 12));
      expect(card.bookOn, '06:00');
      expect(card.bookOff, '14:00');
      expect(card.rosteredMinutes, 480);
      expect(card.pageNumber, 1);
      expect(card.appliesOnWeekday(DateTime.monday), isTrue);
      expect(card.appliesOnWeekday(DateTime.saturday), isFalse);
    });

    test('extracts multiple Job Cards from one page', () async {
      const JobCardParser parser = JobCardParser();

      final result = await parser.parse(
        pageText: <String>[
          '''
WO202
DAY CODE SX
LTP
VALID 01/05/2026 TO 12/12/2026
BOOK ON 07:00
BOOK OFF 15:00

WO301
DAY CODE SO
STP
VALID 01/05/2026 TO 12/12/2026
BOOK ON 08:00
BOOK OFF 16:00
''',
        ],
      );

      expect(result.jobCards, hasLength(2));
      expect(result.jobCards[0].turnNumber, '202');
      expect(result.jobCards[0].dayCode, 'SX');
      expect(result.jobCards[1].turnNumber, '301');
      expect(result.jobCards[1].dayCode, 'SO');
      expect(result.jobCards[1].planType, JobCardPlanType.stp);
    });

    test('reads the printed STP header and ignores creation dates', () async {
      const parser = JobCardParser();

      final result = await parser.parse(pageText: [
        '''
Created 04/11/26 1527
STP WO211 TWThO
STP WO211
DVR
On 15:11
Off 00:57
Hrs 09:46
Days TWThO
From 10/11/26
To 12/11/26
Work WO212 relief
VSTP train movement
''',
      ]);

      final card = result.jobCards.single;
      expect(card.planType, JobCardPlanType.stp);
      expect(card.bookOn, '15:11');
      expect(card.bookOff, '00:57');
      expect(card.rosteredMinutes, 586);
      expect(card.validFrom, DateTime(2026, 11, 10));
      expect(card.validTo, DateTime(2026, 11, 12));
      expect(card.isValidOn(DateTime(2026, 11, 11)), isTrue);
      expect(card.isValidOn(DateTime(2026, 11, 13)), isFalse);
    });

    test('extracts all 16 original Sunday LTP headers without false turns', () async {
      const parser = JobCardParser();
      const rows = <List<String>>[
        ["1","07:19","15:53","08:34"],
        ["2","07:44","13:38","05:54"],
        ["3","07:53","17:38","09:45"],
        ["4","08:43","17:14","08:31"],
        ["5","08:27","15:14","06:47"],
        ["6","13:59","22:53","08:54"],
        ["7","15:35","00:13","08:38"],
        ["8","15:40","00:27","08:47"],
        ["9","17:40","00:54","07:14"],
        ["10","17:59","23:40","05:41"],
        ["9001","07:19","16:04","08:45"],
        ["9002","08:00","16:45","08:45"],
        ["9003","09:00","17:45","08:45"],
        ["9004","14:00","22:45","08:45"],
        ["9005","15:00","23:45","08:45"],
        ["9006","16:09","00:54","08:45"],
      ];
      final result = await parser.parse(pageText: [
        for (final row in rows)
          'Created 07/12/26 1158\nLTP WO${row[0]} SUN\nLTP WO${row[0]}\nDVR\n'
          'On\n${row[1]}\nOff\n${row[2]}\nHrs\n${row[3]}\nDays SUN\n'
          'From 13/12/26\nTo\n09/05/27\nWO103 CONDUCTOR AS PASS\nWO2',
      ]);
      expect(result.hasBlockingWarnings, isFalse);
      expect(result.jobCards, hasLength(16));
      for (var i = 0; i < rows.length; i++) {
        final card = result.jobCards[i];
        expect(card.turnNumber, rows[i][0]);
        expect(card.bookOn, rows[i][1]);
        expect(card.bookOff, rows[i][2]);
        expect(card.validFrom, DateTime(2026, 12, 13));
        expect(card.validTo, DateTime(2027, 5, 9));
        expect(card.dayCode, 'SUN');
      }
    });

    test('blocks import when required fields are missing', () async {
      const JobCardParser parser = JobCardParser();

      final result = await parser.parse(
        pageText: <String>['JOB CARD\nWO201\nBOOK ON 06:00\nBOOK OFF 14:00'],
      );

      expect(result.jobCards, isEmpty);
      expect(result.hasBlockingWarnings, isTrue);
    });
  });
}
