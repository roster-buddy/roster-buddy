import 'package:flutter_test/flutter_test.dart';
import 'package:roster_buddy/core/models/duty.dart';
import 'package:roster_buddy/core/models/duty_type.dart';
import 'package:roster_buddy/core/models/roster_source.dart';
import 'package:roster_buddy/features/pay/roster_pay.dart';

PayEstimate estimate(PayPeriod period, {HpaEstimate? hpa}) =>
    PayEstimate(period, const [], 5000, 0, 0, 0, 0, '1257L', hpa: hpa);

PayTurn turn(DateTime day, double flat, {bool sunday = false}) => PayTurn(
  duty: Duty(date: day, source: RosterSource.manual, dutyType: DutyType.working),
  baselineMinutes: 480, allocatedMinutes: 480, finalMinutes: 540,
  restDay: !sunday, sunday: sunday, flatPay: flat,
  overtimeMinutes: 60, overtimePay: 10,
);

void main() {
  final january = PayPeriod.containing(DateTime.utc(2026, 12, 27));

  test('early New Year payment counts as the first scheduled slot', () {
    final first = january.offset(-1);
    expect(first.scheduledPayday, DateTime.utc(2027, 1, 1));
    expect(first.payday, DateTime.utc(2026, 12, 31));
    expect(first.isHpaPeriod, isFalse);
    expect(january.payday, DateTime.utc(2027, 1, 29));
    expect(january.isHpaPeriod, isTrue);
    expect(january.offset(1).isHpaPeriod, isFalse);
    expect(PayPeriod.shownOnHome(DateTime(2026, 12, 31)).isHpaPeriod, isFalse);
    expect(PayPeriod.shownOnHome(DateTime(2027, 1, 1)).isHpaPeriod, isTrue);
    expect(PayPeriod.shownOnHome(DateTime(2027, 1, 30)).isHpaPeriod, isFalse);
  });

  test('second slot can be February and happens once in each year', () {
    final next = january.offset(14);
    expect(next.payday, DateTime.utc(2028, 2, 25));
    expect(next.isHpaPeriod, isTrue);
    for (var year = 2026; year < 2041; year++) {
      final periods = List.generate(220, (i) => january.offset(i - 20))
          .where((p) => p.scheduledPayday.year == year).toList();
      expect(periods.where((p) => p.isHpaPeriod).single, same(periods[1]));
    }
  });

  test('provisional HPA affects projection and deductions only, exactly once', () {
    const hpa = HpaEstimate(HpaInput(priorEstimate: 1000, withBriefings: 1080));
    final normal = estimate(january);
    final pay = estimate(january, hpa: hpa);
    expect(pay.gross, normal.gross);
    expect(pay.net, normal.net);
    expect(pay.projected.gross, 6000);
    expect(pay.projected.projected.gross, 6000);
    expect(pay.projected.paye, greaterThan(normal.paye));
    expect(pay.projected.nationalInsurance, greaterThan(normal.nationalInsurance));
    expect(pay.projected.net! - pay.net!, closeTo(580, .01));
    expect(estimate(january.offset(-1), hpa: hpa).projected.gross, normal.gross);
    expect(estimate(january.offset(1), hpa: hpa).projected.gross, normal.gross);
  });

  test('briefing option and confirmed gross, including zero, replace the forecast', () {
    final input = HpaInput.fromJson({
      'priorEstimate': 1000, 'withBriefings': 1080, 'includeBriefings': true,
    });
    expect(HpaEstimate(input).forecast, 1080);
    for (final actual in [0.0, 1020.49]) {
      final updated = HpaInput.fromJson({...input.toJson(), 'actual': actual});
      final pay = estimate(january, hpa: HpaEstimate(updated));
      expect(pay.gross, 5000 + actual);
      expect(pay.projected.gross, pay.gross);
      expect(pay.includesHpaEstimate, isFalse);
      expect(pay.hpa!.forecast, 1080);
    }
  });

  test('13 unique periods, excluding basic, earlier HPA and unworked or excluded RDW', () {
    final target = january.offset(14);
    final periods = target.hpaReference;
    expect(periods.first.start, DateTime.utc(2026, 11, 29));
    expect(periods.last.end, DateTime.utc(2027, 11, 27));
    final history = [
      for (final p in periods)
        PayEstimate(p, [
          turn(p.start, 50, sunday: true),
          turn(p.start.add(const Duration(days: 1)), 200),
          turn(p.start.add(const Duration(days: 2)), 200),
        ], 5000, 0, 0, 0, 20, '1257L',
          scheduledRestDays: [turn(p.start.add(const Duration(days: 3)), 200)],
          excludedRestDays: {payDateKey(p.start.add(const Duration(days: 2)))},
          manualOvertimeMinutes: 120, manualOvertimeRate: 25,
          hpa: const HpaEstimate(HpaInput(actual: 1500))),
    ];
    final data = [...history, history.first, history.last.projected, estimate(target)];
    final hpa = HpaEstimate.fromHistory(const HpaInput(), target, data);
    expect(hpa.periods, 13);
    expect(hpa.forecast, 300);
    expect(HpaEstimate.fromHistory(const HpaInput(arrears: 130, includeBriefings: true),
        target, data).forecast, 330);
    expect(HpaEstimate.fromHistory(const HpaInput(), target, data.skip(2)).forecast, isNull);
    expect(estimate(target).gross, 5000);
  });

  test('incomplete roster history is never counted as a complete period', () {
    final days = <String, Duty>{};
    for (var i = 0; i < 28; i++) {
      final date = january.start.add(Duration(days: i));
      days[payDateKey(date)] = Duty(date: date, source: RosterSource.baseRoster,
          dutyType: DutyType.restDay);
    }
    expect(hasHpaHistory(january, days), isTrue);
    days.remove(payDateKey(january.start));
    expect(hasHpaHistory(january, days), isFalse);
  });
}
