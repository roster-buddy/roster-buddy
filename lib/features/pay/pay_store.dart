import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/models/duty.dart';
import '../../core/models/duty_type.dart';
import '../../core/services/duty_resolver.dart';
import 'pay_sync.dart';
import 'roster_pay.dart';

class PayStore {
  PayStore(this.userId);

  final String userId;
  static final changes = ValueNotifier<int>(0);
  static final _accounts = <String, PaySync>{};
  PaySync get sync => _accounts.putIfAbsent(userId, () {
    final account = PaySync(
        userId, AccountPayRemote(userId), SharedPreferencesAsync());
    account.changes.addListener(() => changes.value++);
    return account;
  });

  List<PayRates> _rates(PayRows rows) => [
    for (final entry in rows.entries)
      if (entry.key.startsWith('rate.') && entry.value.payload != null)
        PayRates.fromJson(entry.value.payload),
  ]..sort((a, b) => a.effective.compareTo(b.effective));

  Future<List<PayRates>> rates() async => _rates(await sync.rows());

  Future<void> saveRates(PayRates item, {DateTime? replaces}) {
    final date = payDateKey(item.effective);
    return sync.edit({
      if (replaces != null && payDateKey(replaces) != date)
        'rate.${payDateKey(replaces)}': null,
      'rate.$date': item.toJson(),
    });
  }

  Future<List<SavedPayslip>> payslips() async {
    final rows = await sync.rows();
    return [
      for (final entry in rows.entries)
        if (entry.key.startsWith('slip.') && entry.value.payload != null)
          SavedPayslip.fromJson(entry.value.payload, revision: entry.value.revision),
    ]..sort((a, b) => b.period.start.compareTo(a.period.start));
  }

  Future<SavedPayslip> withAttachment(SavedPayslip slip) async {
    final encoded = await sync.attachment(
        'slip.${payDateKey(slip.period.start)}', slip.revision);
    return SavedPayslip(slip.period, slip.net, slip.name, encoded);
  }

  Future<void> savePayslip(SavedPayslip slip) => sync.edit({
    'slip.${payDateKey(slip.period.start)}': slip.toJson()..remove('file'),
  }, file: slip.encodedFile);

  String _restDayKey(PayPeriod period) =>
      'excluded-rest-days.${payDateKey(period.start)}';

  Future<void> saveExcludedRestDays(PayPeriod period, Set<String> dates) =>
      sync.edit({_restDayKey(period): dates.toList()..sort()});

  String _overtimeKey(PayPeriod period) =>
      'overtime-minutes.${payDateKey(period.start)}';

  Future<void> saveOvertimeMinutes(PayPeriod period, int? minutes) =>
      sync.edit({_overtimeKey(period): minutes});

  String _hpaKey(PayPeriod period) => 'hpa.${payDateKey(period.start)}';

  Future<void> saveHpa(PayPeriod period, HpaInput input) {
    if (!period.isHpaPeriod) throw ArgumentError('Not the annual HPA period');
    return sync.edit({_hpaKey(period): input.toJson()});
  }

  Future<PayEstimate?> estimate(PayPeriod period) async {
    final rows = await sync.rows();
    final history = _rates(rows);
    if (history.isEmpty || history.first.effective.isAfter(period.start)) {
      return null;
    }
    final roster = await _roster(period.start, period.end);
    final hpa = period.isHpaPeriod ? await _holidayPay(period, rows, history) : null;
    return _calculate(period, rows, history, roster, hpa: hpa);
  }

  Future<_PayRoster> _roster(DateTime start, DateTime end) async {
    Map<String, Duty> base = {};
    Map<String, Duty> allocated = {};
    final duties = await DutyResolver().getResolvedDutiesForRange(
      start, end,
      onRosterVersions: (baseline, allocations) {
        base = baseline;
        allocated = allocations;
      },
    );
    return (duties: duties, base: base, allocated: allocated);
  }

  Future<HpaEstimate> _holidayPay(
    PayPeriod target, PayRows rows, List<PayRates> history,
  ) async {
    final input = HpaInput.fromJson(rows[_hpaKey(target)]?.payload);
    if (input.priorEstimate != null) return HpaEstimate(input);
    final now = DateTime.now();
    final today = DateTime.utc(now.year, now.month, now.day);
    final periods = target.hpaReference.where((p) =>
        p.end.isBefore(today) && !history.first.effective.isAfter(p.start)).toList();
    final completed = <PayEstimate>[];
    // Short batches keep multiple roster versions below the API row limit.
    // No recursive estimates, payslip reads or annual queries on other paydays.
    for (var i = 0; i < periods.length; i += 4) {
      final batch = periods.skip(i).take(4);
      try {
        final roster = await _roster(batch.first.start, batch.last.end)
            .timeout(const Duration(seconds: 15));
        for (final p in batch) {
          if (!hasHpaHistory(p, roster.duties)) continue;
          completed.add(_calculate(p, rows, history, roster));
        }
      } catch (_) {
        // Don't treat failed history reads as zero earnings, or lose regular pay.
        break;
      }
    }
    return HpaEstimate.fromHistory(input, target, completed);
  }

  PayEstimate _calculate(PayPeriod period, PayRows rows, List<PayRates> history,
      _PayRoster roster, {HpaEstimate? hpa}) {
    PayRates rateFor(DateTime day) =>
        history.lastWhere((rate) => !rate.effective.isAfter(day));
    final (:duties, :base, :allocated) = roster;
    final turns = <PayTurn>[];
    final scheduledRestDays = <PayTurn>[];
    final now = DateTime.now();
    var basic = 0.0;
    for (
      var day = period.start;
      !day.isAfter(period.end);
      day = day.add(const Duration(days: 1))
    ) {
      final rates = rateFor(day);
      basic += rates.salary / 13 / 28;
      final key = day.toIso8601String().substring(0, 10);
      final duty = duties[key];
      if (duty == null || !duty.dutyType.countsAsWorking) continue;
      final turn = calculatePayTurn(duty, base[key], allocated[key], rates);
      if (turn.isPayableAt(now)) {
        turns.add(turn);
      } else if (turn.restDay &&
          (allocated[key]?.dutyType.countsAsWorking == true ||
              (duty.remarks ?? '').toUpperCase().contains('(RDW)'))) {
        // Only an allocated or explicitly recorded shift, not an open request.
        scheduledRestDays.add(turn);
      }
    }
    final deductions = rateFor(period.end);
    final excluded = (rows[_restDayKey(period)]?.payload as List?)?.cast<String>();
    return PayEstimate(
      period,
      turns,
      basic,
      deductions.brass,
      deductions.pension,
      deductions.other,
      deductions.safetyBrief,
      deductions.taxCode,
      hpa: hpa,
      excludedRestDays: excluded?.toSet() ?? {},
      scheduledRestDays: scheduledRestDays,
      manualOvertimeMinutes: rows[_overtimeKey(period)]?.payload as int?,
      manualOvertimeRate: deductions.overtime,
    );
  }
}

class SavedPayslip {
  const SavedPayslip(this.period, this.net, this.name, this.encodedFile,
      {this.revision = ''});
  final String revision;
  final PayPeriod period;
  final double net;
  final String name;
  final String encodedFile;

  factory SavedPayslip.fromJson(Map<String, dynamic> json,
      {String revision = ''}) => SavedPayslip(
    PayPeriod(DateTime.parse(json['start'] as String)),
    (json['net'] as num).toDouble(),
    json['name'] as String,
    json['file'] as String? ?? '',
    revision: revision,
  );

  Map<String, dynamic> toJson() => {
    'start': period.start.toIso8601String(),
    'net': net,
    'name': name,
    'file': encodedFile,
  };
}

typedef _PayRoster = ({
  Map<String, Duty> duties,
  Map<String, Duty> base,
  Map<String, Duty> allocated,
});
