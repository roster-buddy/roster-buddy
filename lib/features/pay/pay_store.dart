import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/models/duty.dart';
import '../../core/models/duty_type.dart';
import '../../core/services/duty_resolver.dart';
import 'roster_pay.dart';

class PayStore {
  PayStore(this.userId);

  final String userId;
  static final changes = ValueNotifier<int>(0);
  final _prefs = SharedPreferencesAsync();

  String _key(String name) => 'pay.$userId.$name';

  Future<List<PayRates>> rates() async {
    final entries = await _prefs.getStringList(_key('rates')) ?? [];
    return entries.map((value) => PayRates.fromJson(jsonDecode(value))).toList()
      ..sort((a, b) => a.effective.compareTo(b.effective));
  }

  Future<void> saveRates(PayRates item, {DateTime? replaces}) async {
    final entries = await rates();
    entries.removeWhere(
      (entry) =>
          entry.effective == item.effective || entry.effective == replaces,
    );
    entries.add(item);
    await _prefs.setStringList(
      _key('rates'),
      entries.map((entry) => jsonEncode(entry.toJson())).toList(),
    );
    changes.value++;
  }

  Future<List<SavedPayslip>> payslips() async {
    final entries = await _prefs.getStringList(_key('slips')) ?? [];
    return entries
        .map((entry) => SavedPayslip.fromJson(jsonDecode(entry)))
        .toList()
      ..sort((a, b) => b.period.start.compareTo(a.period.start));
  }

  Future<void> savePayslip(SavedPayslip slip) async {
    final entries = await payslips();
    entries.removeWhere((entry) => entry.period.start == slip.period.start);
    entries.add(slip);
    await _prefs.setStringList(
      _key('slips'),
      entries.map((entry) => jsonEncode(entry.toJson())).toList(),
    );
    changes.value++;
  }

  Future<PayEstimate?> estimate(PayPeriod period) async {
    final history = await rates();
    if (history.isEmpty || history.first.effective.isAfter(period.start)) {
      return null;
    }

    PayRates rateFor(DateTime day) =>
        history.lastWhere((rate) => !rate.effective.isAfter(day));

    Map<String, Duty> base = {};
    Map<String, Duty> allocated = {};
    final duties = await DutyResolver().getResolvedDutiesForRange(
      period.start,
      period.end,
      onRosterVersions: (baseline, allocations) {
        base = baseline;
        allocated = allocations;
      },
    );
    final turns = <PayTurn>[];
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
      if (day.weekday == DateTime.sunday && !hasFinished(duty, now)) continue;
      turns.add(calculatePayTurn(duty, base[key], allocated[key], rates));
    }
    final deductions = rateFor(period.end);
    return PayEstimate(
      period,
      turns,
      basic,
      deductions.brass,
      deductions.pension,
      deductions.other,
      deductions.safetyBrief,
      deductions.taxCode,
    );
  }

  static bool hasFinished(Duty duty, DateTime now) {
    final date = duty.date;
    final today = DateTime(now.year, now.month, now.day);
    final start = DateTime(date.year, date.month, date.day);
    final parts = duty.bookOn?.split(':');
    final minutes = dutyMinutes(duty);
    if (parts == null || parts.length != 2 || minutes == null) {
      return start.isBefore(today);
    }
    final hour = int.tryParse(parts.first);
    final minute = int.tryParse(parts.last);
    if (hour == null || minute == null) return start.isBefore(today);
    return !now.isBefore(
      start.add(Duration(hours: hour, minutes: minute + minutes)),
    );
  }
}

class SavedPayslip {
  const SavedPayslip(this.period, this.net, this.name, this.encodedFile);
  final PayPeriod period;
  final double net;
  final String name;
  final String encodedFile;

  factory SavedPayslip.fromJson(Map<String, dynamic> json) => SavedPayslip(
    PayPeriod(DateTime.parse(json['start'] as String)),
    (json['net'] as num).toDouble(),
    json['name'] as String,
    json['file'] as String,
  );

  Map<String, dynamic> toJson() => {
    'start': period.start.toIso8601String(),
    'net': net,
    'name': name,
    'file': encodedFile,
  };
}
