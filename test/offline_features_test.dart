import 'package:flutter_test/flutter_test.dart';
import 'package:roster_buddy/core/models/job_card.dart';
import 'package:roster_buddy/core/services/job_card_service.dart';
import 'package:roster_buddy/features/authentication/offline_cards.dart';
import 'package:roster_buddy/features/authentication/offline_edits.dart';

void main() {
  test('duty plan is exclusive, including missing and very short term plans', () {
    for (final plan in JobCardPlanType.values) {
      expect(matchesDutyPlan(plan, true), plan == JobCardPlanType.stp);
      expect(matchesDutyPlan(plan, false), plan == JobCardPlanType.ltp);
    }
  });

  test('cache holds today through day six, crossing New Year', () {
    final days = cardWindow(DateTime(2026, 12, 28, 23));
    expect(days.length, 7);
    expect(days.first, '2026-12-28');
    expect(days.last, '2027-01-03');
    expect(cardWindow(DateTime(2026, 12, 29)), isNot(contains(days.first)));
  });

  test('edits have separate keys and valid 24-hour times', () {
    expect(queueKey('a', '2026-12-28', 'note'), isNot(queueKey('b', '2026-12-28', 'note')));
    expect(queueKey('a', '2026-12-28', 'note'), isNot(queueKey('a', '2026-12-28', 'time')));
    expect(validTime('00:00'), isTrue);
    expect(validTime('23:59'), isTrue);
    expect(validTime('24:00'), isFalse);
    expect(validTime('13:60'), isFalse);
  });
}
