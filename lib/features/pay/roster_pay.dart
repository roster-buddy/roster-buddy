import 'dart:math' as math;

import '../../core/models/duty.dart';
import '../../core/models/duty_type.dart';

String payDateKey(DateTime date) => date.toIso8601String().substring(0, 10);

String payMoney(num value) {
  final parts = value.abs().toStringAsFixed(2).split('.');
  final whole = parts.first.replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );
  return '${value < 0 ? '−' : ''}£$whole.${parts.last}';
}

// Standard England and Wales bank holidays, computed locally so projected pay
// dates and Home rollover also work offline. Special one-off holidays require
// an updated calendar (see https://www.gov.uk/bank-holidays).
bool _isEnglandWalesBankHoliday(DateTime value) {
  final date = DateTime.utc(value.year, value.month, value.day);
  final year = date.year;
  final newYear = DateTime.utc(year, 1, 1);
  final christmas = DateTime.utc(year, 12, 25);
  final boxingDay = DateTime.utc(year, 12, 26);

  // Gregorian Easter Sunday (Meeus/Jones/Butcher algorithm).
  final a = year % 19;
  final b = year ~/ 100;
  final c = year % 100;
  final d = b ~/ 4;
  final e = b % 4;
  final f = (b + 8) ~/ 25;
  final g = (b - f + 1) ~/ 3;
  final h = (19 * a + b - d - g + 15) % 30;
  final i = c ~/ 4;
  final k = c % 4;
  final l = (32 + 2 * e + 2 * i - h - k) % 7;
  final m = (a + 11 * h + 22 * l) ~/ 451;
  final n = h + l - 7 * m + 114;
  final easter = DateTime.utc(year, n ~/ 31, n % 31 + 1);

  DateTime firstMonday(int month) {
    final first = DateTime.utc(year, month);
    return first.add(Duration(days: (DateTime.monday - first.weekday) % 7));
  }

  DateTime lastMonday(int month) {
    final last = DateTime.utc(year, month + 1, 0);
    return last.subtract(Duration(days: (last.weekday - DateTime.monday) % 7));
  }

  final holidays = <DateTime>{
    newYear, christmas, boxingDay,
    easter.subtract(const Duration(days: 2)),
    easter.add(const Duration(days: 1)),
    firstMonday(5), lastMonday(5), lastMonday(8),
  };
  for (final holiday in [newYear, christmas, boxingDay]) {
    if (holiday.weekday < DateTime.saturday) continue;
    var substitute = holiday;
    do {
      substitute = substitute.add(const Duration(days: 1));
    } while (substitute.weekday >= DateTime.saturday ||
        holidays.contains(substitute));
    holidays.add(substitute);
  }
  return holidays.contains(date);
}

class PayPeriod {
  const PayPeriod(this.start);
  final DateTime start;

  static PayPeriod containing(DateTime date) {
    final anchor = DateTime.utc(2026, 10, 4);
    final day = DateTime.utc(date.year, date.month, date.day);
    return PayPeriod(
      anchor.add(
        Duration(days: (day.difference(anchor).inDays / 28).floor() * 28),
      ),
    );
  }

  static PayPeriod shownOnHome(DateTime date) {
    final current = containing(date);
    final previous = current.offset(-1);
    final day = DateTime.utc(date.year, date.month, date.day);
    return day.isBefore(previous.rolloverDay) ? previous : current;
  }

  DateTime get rolloverDay => payday.add(const Duration(days: 1));

  // Browser timers use a signed 32-bit millisecond delay. A full four-week
  // delay overflows that limit and may run immediately on Safari.
  Duration homeRefreshDelay(DateTime now) {
    final day = rolloverDay;
    final midnight = DateTime(day.year, day.month, day.day);
    final remaining = midnight.difference(now);
    const maximum = Duration(hours: 12);
    if (remaining <= Duration.zero) return const Duration(seconds: 1);
    return remaining > maximum ? maximum : remaining;
  }

  DateTime get end => start.add(const Duration(days: 27));
  DateTime get scheduledPayday => end.add(const Duration(days: 6));

  // Count the four-weekly slots before moving any bank holiday payment.
  bool get isHpaPeriod =>
      offset(-1).scheduledPayday.year == scheduledPayday.year &&
      offset(-2).scheduledPayday.year != scheduledPayday.year;

  // Provisional cut-off pending reconciliation with the HPA payslip.
  // Use exactly 13 periods even in years with 14 pay dates.
  List<PayPeriod> get hpaReference {
    final december = DateTime.utc(scheduledPayday.year - 1, 12);
    var last = offset(-1);
    while (!last.end.isBefore(december)) {
      last = last.offset(-1);
    }
    return List.generate(13, (index) => last.offset(index - 12));
  }

  DateTime get payday {
    var day = scheduledPayday;
    while (day.weekday >= DateTime.saturday || _isEnglandWalesBankHoliday(day)) {
      day = day.subtract(const Duration(days: 1));
    }
    return day;
  }

  PayPeriod offset(int periods) =>
      PayPeriod(start.add(Duration(days: periods * 28)));
}

class PayRates {
  const PayRates(this.effective, this.taxCode, this.amounts);
  final DateTime effective;
  final String taxCode;
  final List<double> amounts;

  double get salary => amounts[0];
  double get restDay => amounts[1];
  double get sunday => amounts[2];
  double get overtime => amounts[3];
  double get brass => amounts[4];
  double get pension => amounts[5];
  double get other => amounts[6];
  double get safetyBrief => amounts[7];

  static const labels = [
    'Basic annual salary',
    'Mon–Fri rest-day payment per turn',
    'Sunday payment per turn',
    'Overtime hourly rate (time and a half)',
    'Smart BRASS2 per four weeks',
    'Smart Pension per four weeks',
    'Other deductions after tax per four weeks',
    'Driver safety brief per four weeks',
  ];

  Map<String, dynamic> toJson() => {
    'effective': effective.toIso8601String(),
    'taxCode': taxCode,
    'amounts': amounts,
  };

  factory PayRates.fromJson(Map<String, dynamic> json) => PayRates(
    DateTime.parse(json['effective'] as String),
    json['taxCode'] as String,
    (json['amounts'] as List).map((item) => (item as num).toDouble()).toList(),
  );

  static bool supportsTaxCode(String value) =>
      RegExp(r'^(?:\d+[LMNT]|K\d+|BR|D0|D1|NT|0T)(?:\s+(?:W1|M1|X))?$')
          .hasMatch(value);
}

class PayTurn {
  const PayTurn({
    required this.duty,
    required this.baselineMinutes,
    required this.allocatedMinutes,
    required this.finalMinutes,
    required this.restDay,
    required this.sunday,
    required this.flatPay,
    required this.overtimePay,
    required this.overtimeMinutes,
  });

  final Duty duty;
  final int? baselineMinutes;
  final int? allocatedMinutes;
  final int? finalMinutes;
  final bool restDay;
  final bool sunday;
  final double flatPay;
  final double overtimePay;
  double get amount => flatPay + overtimePay;
  final int overtimeMinutes;

  bool isPayableAt(DateTime now) {
    if (!restDay && !sunday) return true;

    return dutyFinishedAt(duty, now, allowUntimed: sunday);
  }
}

bool dutyFinishedAt(Duty duty, DateTime now, {bool allowUntimed = false}) {
    final date = duty.date;
    final start = _timeMinutes(duty.bookOn);
    final end = _timeMinutes(duty.bookOff);
    if (start == null || end == null || start == end) {
      // Preserve the existing Sunday fallback for historical untimed duties.
      return allowUntimed &&
          DateTime(
            date.year,
            date.month,
            date.day,
          ).isBefore(DateTime(now.year, now.month, now.day));
    }

    final bookOff = DateTime(
      date.year,
      date.month,
      date.day + (end < start ? 1 : 0),
      end ~/ 60,
      end % 60,
    );
    return !now.isBefore(bookOff);
}

int? _timeMinutes(String? time) {
  final match = RegExp(r'^([01]?\d|2[0-3]):([0-5]\d)$')
      .firstMatch(time?.trim() ?? '');
  if (match == null) return null;
  return int.parse(match[1]!) * 60 + int.parse(match[2]!);
}

int? dutyMinutes(Duty? duty, {bool preferRostered = false}) {
  if (duty == null) return null;
  final rostered = duty.rosteredMinutes;
  if (preferRostered && rostered != null && rostered > 0) return rostered;
  final start = _timeMinutes(duty.bookOn);
  final end = _timeMinutes(duty.bookOff);
  if (start != null && end != null && start != end) {
    return (end - start + 1440) % 1440;
  }
  return rostered != null && rostered > 0 ? rostered : null;
}

// A driver-confirmed payroll correction belongs to the personal duty record.
final _confirmedPayrollPattern = RegExp(
    r'\[PAYROLL:(RW|O:(?:[01]\d|2[0-3]):[0-5]\d-(?:[01]\d|2[0-3]):[0-5]\d)\]');

String? confirmedPayrollAttendance(Duty? duty) =>
    _confirmedPayrollPattern.allMatches(duty?.remarks ?? '').lastOrNull?.group(1);

String withConfirmedPayrollAttendance(String remarks, String type,
    {required String plannedOn, required String plannedOff}) {
  final notes = remarks.replaceAll(_confirmedPayrollPattern, '').trim();
  final tag = type == 'RW' ? 'RW' : 'O:$plannedOn-$plannedOff';
  return '${notes.isEmpty ? '' : '$notes\n'}[PAYROLL:$tag]';
}

({String on, String off})? confirmedPayrollBooking(Duty? duty) {
  final code = confirmedPayrollAttendance(duty);
  if (code == null || !code.startsWith('O:')) return null;
  final times = code.substring(2).split('-');
  return (on: times[0], off: times[1]);
}

/// Spare keeps its rostered guarantee, but a shorter allocated turn earns
/// overtime from its own booked duration. A longer allocation earns the
/// excess above Spare once, including any subsequent extension.
int? spareOvertimeThreshold(int? spareMinutes, int? bookedMinutes) {
  if (spareMinutes == null) return bookedMinutes;
  if (bookedMinutes == null) return spareMinutes;
  return math.min(spareMinutes, bookedMinutes);
}

/// Normalize an explicit payroll overtime row to the same total-pay basis.
/// The printed O entry may describe only the extension of a longer Spare job.
int payrollOvertimeForPay(Duty? base, int plannedMinutes, int workedMinutes) {
  final threshold = base?.isSpare == true
      ? spareOvertimeThreshold(dutyMinutes(base, preferRostered: true), plannedMinutes)
      : plannedMinutes;
  return math.max(0, workedMinutes - (threshold ?? plannedMinutes));
}

({int? baseline, int? allocated, int? actual, bool restDay, bool sunday, int overtime})
measurePayTurn(Duty duty, Duty? base, Duty? allocation) {
  final working = duty.dutyType.countsAsWorking;
  final sunday = working && duty.date.weekday == DateTime.sunday;
  final payroll = confirmedPayrollAttendance(duty);
  final payrollBooking = confirmedPayrollBooking(duty);
  final restDay = working && !sunday &&
      (payroll == 'RW' || (payroll == null &&
          (duty.isRestDayWorking ||
              (duty.date.weekday <= DateTime.friday &&
                  base?.dutyType == DutyType.restDay))));
  final spare =
      base?.isSpare == true;
  final bookedDuty = restDay
      ? (allocation?.dutyType.countsAsWorking == true ? allocation : null)
      : allocation ?? base;
  final allocated = dutyMinutes(bookedDuty);
  final payrollMinutes = payrollBooking == null ? null
      : ((_timeMinutes(payrollBooking.off)! - _timeMinutes(payrollBooking.on)! + 1440) % 1440);
  final effectiveBooking = payrollMinutes != null && payrollMinutes > 0
      ? payrollMinutes : allocated;
  final baseline = !restDay && spare
      ? spareOvertimeThreshold(dutyMinutes(base, preferRostered: true), effectiveBooking)
      : effectiveBooking;
  final actual = dutyMinutes(duty);
  final overtime =
      working && !sunday && baseline != null && actual != null
      ? math.max(0, actual - baseline)
      : 0;

  return (baseline: baseline, allocated: allocated, actual: actual,
      restDay: restDay, sunday: sunday, overtime: overtime);
}

/// Extended Spare allocations can be printed as ordinary planned time without
/// a separate overtime code. Match the complete shift, never infer RDW or pay
/// from duration alone. This checks the recorded times, not payment receipt.
bool matchesExtendedSpareTimes(Duty duty, Duty? base, Duty? allocation,
    {required String payrollOn, required String payrollOff}) {
  if (base?.isSpare != true || confirmedPayrollAttendance(duty) != null ||
      !duty.dutyType.countsAsWorking || payrollOn == payrollOff ||
      duty.bookOn != payrollOn || duty.bookOff != payrollOff) return false;
  final pay = measurePayTurn(duty, base, allocation);
  return !pay.restDay && !pay.sunday && pay.overtime > 0;
}

/// A Spare allocation can already include an approved overtime extension.
/// In that case the payroll rostered column shows the shorter pre-extension
/// clock, while the latest allocation and the worked column both show the
/// full turn. Treat it as matching only if the start, worked clocks and
/// independently calculated overtime all agree. Explicit personal payroll
/// corrections remain authoritative.
bool timesheetOvertimeBookingMatches(Duty duty, Duty? base, Duty? allocation, {
  required String rosteredOn, required String rosteredOff,
  required String workedOn, required String workedOff,
  required int expectedOvertime,
}) {
  final booked = allocation ?? base;
  final confirmed = confirmedPayrollBooking(duty);
  if ((confirmed?.on ?? booked?.bookOn) == rosteredOn &&
      (confirmed?.off ?? booked?.bookOff) == rosteredOff) return true;
  if (confirmed != null || booked == null || expectedOvertime <= 0 ||
      booked.bookOn != rosteredOn || booked.bookOn != workedOn ||
      booked.bookOff != workedOff ||
      !matchesExtendedSpareTimes(duty, base, allocation,
          payrollOn: workedOn, payrollOff: workedOff)) return false;
  final start = _timeMinutes(rosteredOn);
  final end = _timeMinutes(rosteredOff);
  final workedEnd = _timeMinutes(workedOff);
  if (start == null || end == null || workedEnd == null) return false;
  final rostered = (end - start + 1440) % 1440;
  final worked = (workedEnd - start + 1440) % 1440;
  return rostered > 0 && worked > rostered &&
      measurePayTurn(duty, base, allocation).overtime == expectedOvertime;
}

/// The same comparison used by the timesheet review, without changing pay
/// or the user's recorded duty.
List<String> timesheetAttendanceDifferences(Duty? duty, Duty? base, Duty? allocation, {
  required bool isRdw,
  bool additionalOvertime = false,
  required String rosteredOn, required String rosteredOff,
  required String workedOn, required String workedOff,
  required int expectedOvertime,
}) {
  if (duty == null) return ['No Roster Buddy entry'];
  final pay = measurePayTurn(duty, base, allocation);
  return [
    if (pay.restDay != isRdw) 'Rest-day working classification differs',
    if (duty.bookOn != workedOn || duty.bookOff != workedOff) 'Worked times differ',
    if (!isRdw || additionalOvertime) ...[
      if (!timesheetOvertimeBookingMatches(duty, base, allocation,
          rosteredOn: rosteredOn, rosteredOff: rosteredOff,
          workedOn: workedOn, workedOff: workedOff,
          expectedOvertime: expectedOvertime)) 'Booked times differ',
      if (pay.overtime != expectedOvertime)
        'Overtime differs by ${(pay.overtime - expectedOvertime).abs()} min',
    ],
  ];
}

/// OW may indicate rest-day working with additional overtime. Match it
/// only where the existing roster independently confirms RDW. Do not
/// reinterpret an uncorroborated code or overwrite a classified rest day.
({List<String> differences, String? awaiting}) timesheetAttendanceReview(
    Duty? duty, Duty? base, Duty? allocation, {
  required String code,
  required String rosteredOn, required String rosteredOff,
  required String workedOn, required String workedOff,
  required int expectedOvertime,
}) {
  final rdw = duty != null && measurePayTurn(duty, base, allocation).restDay;
  if (code == 'OW' && !rdw) {
    return (differences: <String>[],
        awaiting: 'OW attendance — check original and rest-day working');
  }
  // A previous release normalized OW to O in saved evidence. Never let an
  // O entry reclassify an existing RDW; the original sheet can distinguish it.
  if (code == 'O' && rdw) {
    return (differences: timesheetAttendanceDifferences(duty, base, allocation,
        isRdw: true, additionalOvertime: true,
        rosteredOn: rosteredOn, rosteredOff: rosteredOff,
        workedOn: workedOn, workedOff: workedOff,
        expectedOvertime: expectedOvertime),
        awaiting: 'O on a rest day — recheck original for OW');
  }
  return (differences: timesheetAttendanceDifferences(duty, base, allocation,
      isRdw: code == 'RW' || code == 'OW',
      additionalOvertime: code == 'OW',
      rosteredOn: rosteredOn, rosteredOff: rosteredOff,
      workedOn: workedOn, workedOff: workedOff,
      expectedOvertime: expectedOvertime), awaiting: null);
}

PayTurn calculatePayTurn(Duty duty, Duty? base, Duty? allocation, PayRates rates) {
  final (:baseline, :allocated, :actual, :restDay, :sunday, :overtime) =
      measurePayTurn(duty, base, allocation);
  return PayTurn(
    duty: duty,
    baselineMinutes: baseline,
    allocatedMinutes: allocated,
    finalMinutes: actual,
    restDay: restDay,
    sunday: sunday,
    flatPay: sunday ? rates.sunday : restDay ? rates.restDay : 0,
    overtimePay: overtime * rates.overtime / 60,
    overtimeMinutes: overtime,
  );
}

class PayEstimate {
  const PayEstimate(
    this.period,
    this.rosteredTurns,
    this.basic,
    this.brass,
    this.pension,
    this.other,
    this.safetyBrief,
    this.taxCode, {
    this.excludedRestDays = const {},
    this.scheduledRestDays = const [],
    this.manualOvertimeMinutes,
    this.manualOvertimeRate = 0,
    this.hpa,
    this.isProjection = false,
  });

  final PayPeriod period;
  final List<PayTurn> rosteredTurns;
  final Set<String> excludedRestDays;
  final List<PayTurn> scheduledRestDays;
  final int? manualOvertimeMinutes;
  final double manualOvertimeRate;
  final HpaEstimate? hpa;
  final bool isProjection;

  double get hpaGross {
    if (hpa == null || !period.isHpaPeriod) return 0;
    return hpa!.input.actual ?? (isProjection ? hpa!.forecast : null) ?? 0;
  }

  bool get includesHpaEstimate => period.isHpaPeriod && hpa != null &&
      hpa!.input.actual == null && hpa!.forecast != null;

  String? get hpaNote {
    if (hpa == null || !period.isHpaPeriod) return null;
    if (hpa!.input.actual != null) return 'EU holiday pay · payslip amount';
    if (hpa!.forecast == null) return 'EU holiday pay not included · check history';
    return 'Includes estimated EU holiday pay';
  }

  List<PayTurn> get turns => rosteredTurns
      .where(
        (turn) =>
            !turn.restDay ||
            !excludedRestDays.contains(payDateKey(turn.duty.date)),
      )
      .toList();

  List<PayTurn> get plannedRestDays => scheduledRestDays
      .where((turn) => !excludedRestDays.contains(payDateKey(turn.duty.date)))
      .toList();

  // Forecast only: do not add future RDW to the completed-day count.
  PayEstimate get projected => PayEstimate(
    period, [...rosteredTurns, ...plannedRestDays], basic, brass, pension,
    other, safetyBrief, taxCode, excludedRestDays: excludedRestDays,
    manualOvertimeMinutes: manualOvertimeMinutes,
    manualOvertimeRate: manualOvertimeRate,
    hpa: hpa, isProjection: true,
  );

  List<PayTurn> get breakdownTurns => [...turns, ...plannedRestDays]
      ..sort((a, b) => a.duty.date.compareTo(b.duty.date));

  Iterable<PayTurn> get recordedRestDays =>
      rosteredTurns.where((turn) => turn.restDay);
  final double basic, brass, pension, other, safetyBrief;
  final String taxCode;

  List<PayTurn> get restDays => turns.where((turn) => turn.restDay).toList();
  List<PayTurn> get sundays => turns.where((turn) => turn.sunday).toList();
  List<PayTurn> get overtime =>
      turns.where((turn) => turn.overtimeMinutes > 0).toList();
  double flatPayFor(Iterable<PayTurn> turns) =>
      turns.fold(0.0, (sum, turn) => sum + turn.flatPay);
  int get overtimeMinutes => manualOvertimeMinutes ??
      overtime.fold<int>(0, (sum, turn) => sum + turn.overtimeMinutes);

  double get overtimePay => manualOvertimeMinutes == null
      ? overtime.fold(0.0, (sum, turn) => sum + turn.overtimePay)
      : overtimeMinutes * manualOvertimeRate / 60;

  double get gross => basic + safetyBrief + overtimePay + flatPayFor(turns) + hpaGross;
  double get taxable => math.max(0.0, gross - brass - pension);

  bool get supportsNet =>
      !period.payday.isBefore(DateTime.utc(2026, 4, 6)) &&
      period.payday.isBefore(DateTime.utc(2027, 4, 6)) &&
      PayRates.supportsTaxCode(taxCode);

  double get nationalInsurance =>
      (taxable - 968).clamp(0, 2900) * .08 + math.max(0, taxable - 3868) * .02;

  double get paye {
    final code = taxCode.split(' ').first;
    switch (code) {
      case 'NT':
        return 0;
      case 'BR':
        return taxable * .20;
      case 'D0':
        return taxable * .40;
      case 'D1':
        return taxable * .45;
    }
    final number = int.tryParse(RegExp(r'\d+').stringMatch(code) ?? '') ?? 0;
    final allowance = code.startsWith('K') ? -(number * 10) : number * 10;
    final annual = math.max(0, taxable * 13 - allowance);
    final amount =
        (annual.clamp(0, 37700) * .20 +
            (annual - 37700).clamp(0, 87440) * .40 +
            math.max(0, annual - 125140) * .45) /
        13;
    return code.startsWith('K') ? math.min(taxable / 2, amount) : amount;
  }

  double? get net =>
      supportsNet ? taxable - paye - nationalInsurance - other : null;
}

/// Reconcile a missing scan code without changing the saved payroll evidence.
bool matchesUncodedOvertime(Duty? duty, Duty? base, Duty? allocation, {
  required String rosteredOn, required String rosteredOff,
  required String workedOn, required String workedOff,
  required int expectedOvertime,
}) {
  if (duty == null || !duty.dutyType.countsAsWorking ||
      expectedOvertime <= 0 || workedOn != rosteredOn) return false;
  final pay = measurePayTurn(duty, base, allocation);
  if (!pay.restDay && base?.isSpare != true) return false;
  return timesheetAttendanceDifferences(duty, base, allocation,
      isRdw: pay.restDay, additionalOvertime: true,
      rosteredOn: rosteredOn, rosteredOff: rosteredOff,
      workedOn: workedOn, workedOff: workedOff,
      expectedOvertime: expectedOvertime).isEmpty;
}

/// Only inputs sync. A calculated forecast is rebuilt from the driver's
/// own four-weekly records and can never become another year's baseline.
class HpaInput {
  const HpaInput({
    this.priorEstimate,
    this.withBriefings,
    this.includeBriefings = false,
    this.arrears = 0,
    this.actual,
  });

  final double? priorEstimate;
  final double? withBriefings;
  final bool includeBriefings;
  final double arrears;
  final double? actual;

  factory HpaInput.fromJson(Map<String, dynamic>? json) => HpaInput(
    priorEstimate: (json?['priorEstimate'] as num?)?.toDouble(),
    withBriefings: (json?['withBriefings'] as num?)?.toDouble(),
    includeBriefings: json?['includeBriefings'] == true,
    arrears: (json?['arrears'] as num?)?.toDouble() ?? 0,
    actual: (json?['actual'] as num?)?.toDouble(),
  );

  Map<String, dynamic> toJson() => {
    if (priorEstimate != null) 'priorEstimate': priorEstimate,
    if (withBriefings != null) 'withBriefings': withBriefings,
    'includeBriefings': includeBriefings,
    'arrears': arrears,
    if (actual != null) 'actual': actual,
  };
}

class HpaEstimate {
  const HpaEstimate(this.input, {this.periods = 0, this.overtime = 0,
    this.restDays = 0, this.sundays = 0, this.briefings = 0});

  final HpaInput input;
  final int periods;
  final double overtime, restDays, sundays, briefings;

  factory HpaEstimate.fromHistory(
    HpaInput input, PayPeriod target, Iterable<PayEstimate> history,
  ) {
    final expected = target.hpaReference.map((p) => payDateKey(p.start)).toSet();
    var overtime = 0.0, restDays = 0.0, sundays = 0.0, briefings = 0.0;
    for (final period in history) {
      if (period.isProjection || !expected.remove(payDateKey(period.period.start))) {
        continue;
      }
      // Use the same manual overtime override and RDW exclusions as Pay.
      // Never use gross, scheduled RDW, basic pay or a previous HPA payment.
      overtime += period.overtimePay;
      restDays += period.flatPayFor(period.restDays);
      sundays += period.flatPayFor(period.sundays);
      briefings += period.safetyBrief;
    }
    return HpaEstimate(input, periods: 13 - expected.length, overtime: overtime,
        restDays: restDays, sundays: sundays, briefings: briefings);
  }

  double? get forecast {
    if (input.priorEstimate != null) {
      return input.includeBriefings
          ? input.withBriefings ?? input.priorEstimate : input.priorEstimate;
    }
    if (periods != 13) return null;
    final eligible = overtime + restDays + sundays + input.arrears +
        (input.includeBriefings ? briefings : 0);
    return (eligible * 100 * 4 / 52).round() / 100;
  }
}

bool hasHpaHistory(PayPeriod period, Map<String, Duty> duties) {
  for (var i = 0; i < 28; i++) {
    final day = period.start.add(Duration(days: i));
    final duty = duties[payDateKey(day)];
    if (duty == null || duty.dutyType == DutyType.unknown ||
        (duty.dutyType.countsAsWorking && !duty.hasTimes)) {
      return false;
    }
  }
  return true;
}
