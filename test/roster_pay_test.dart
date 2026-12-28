import 'package:flutter_test/flutter_test.dart';

import '../lib/core/models/duty.dart';
import '../lib/core/models/duty_type.dart';
import '../lib/core/models/roster_source.dart';
import '../lib/features/pay/roster_pay.dart';

void main() {
  final date = DateTime.utc(2026, 10, 26);
  final rates = PayRates(DateTime.utc(2026, 10, 4), '1257L', [
    65000,
    600,
    650,
    60,
    500,
    250,
    5,
    10,
  ]);
  Duty duty(
    DateTime day,
    String from,
    String to, {
    RosterSource source = RosterSource.manual,
    String? turn,
  }) => Duty(
    date: day,
    source: source,
    dutyType: DutyType.working,
    turnNumber: turn,
    bookOn: from,
    bookOff: to,
  );

  test('four-week work period starts Sunday and pays the following Friday', () {
    final period = PayPeriod.containing(date);
    expect(period.start, DateTime.utc(2026, 10, 4));
    expect(period.end, DateTime.utc(2026, 10, 31));
    expect(period.payday, DateTime.utc(2026, 11, 6));
    expect(period.offset(-1).end, DateTime.utc(2026, 10, 3));
  });

  test('bank holidays bring payday forward without moving the pay period', () {
    final newYear = PayPeriod.containing(DateTime(2026, 12, 16));
    expect(newYear.start, DateTime.utc(2026, 11, 29));
    expect(newYear.end, DateTime.utc(2026, 12, 26));
    expect(newYear.payday, DateTime.utc(2026, 12, 31));
    expect(newYear.rolloverDay, DateTime.utc(2027, 1, 1));
    expect(PayPeriod.shownOnHome(DateTime(2026, 12, 31, 23, 59)).start, newYear.start);
    expect(PayPeriod.shownOnHome(DateTime(2027, 1, 1)).start, newYear.offset(1).start);
    expect(newYear.offset(1).payday, DateTime.utc(2027, 1, 29));

    // Good Friday 26 March 2027 is on the normal four-week pay cycle.
    expect(newYear.offset(3).payday, DateTime.utc(2027, 3, 25));

    // Boxing Day on Friday, with Christmas also a holiday on Thursday.
    expect(PayPeriod(DateTime.utc(2025, 11, 23)).payday, DateTime.utc(2025, 12, 24));
  });

  test('an explicit Saturday RDW is classified separately from a normal duty', () {
    final printed = Duty(
      date: DateTime(2026, 12, 19),
      source: RosterSource.sevenDay,
      dutyType: DutyType.working,
      amendmentCode: 'RDW',
      turnNumber: '207',
      bookOn: '05:16',
      bookOff: '14:08',
    );
    expect(measurePayTurn(printed, null, printed).restDay, isTrue);
    expect(measurePayTurn(printed, null, printed).overtime, 0);
    final ordinary = duty(printed.date, '05:16', '14:08',
        source: RosterSource.sevenDay, turn: '207');
    expect(measurePayTurn(ordinary, null, ordinary).restDay, isFalse);
  });

  test('Home displays the previous period through the end of payday', () {
    final previousEnd = DateTime.utc(2026, 11, 28);
    for (final day in [
      DateTime(2026, 11, 29),
      DateTime(2026, 12, 2),
      DateTime(2026, 12, 4, 23, 59, 59),
    ]) {
      expect(PayPeriod.shownOnHome(day).end, previousEnd);
    }
    expect(
      PayPeriod.shownOnHome(DateTime(2026, 12, 5)).start,
      DateTime.utc(2026, 11, 29),
    );
  });

  test('217–220, 616–617 and spare abbreviations share display and pay baseline', () {
    for (final code in ['217', '218', '219', '220', '616', '617', 'Sp', 'SP', 'spare', ' Spare ']) {
      final base = duty(date, '13:00', '21:45',
          source: RosterSource.baseRoster, turn: code);
      final allocated = duty(date, '13:37', '23:11',
          source: RosterSource.sevenDay, turn: '209');
      expect(base.turnNumber, code);
      expect(base.displayTurnNumber, 'Spare');
      expect(base.displayTurnLabel, 'Spare');
      expect(calculatePayTurn(allocated, base, allocated, rates).overtimeMinutes, 49);
    }
    expect(duty(date, '13:00', '21:45', turn: '216').displayTurnLabel, 'Turn 216');
  });

  test('extended Spare times match without a separate O code only when both clocks agree', () {
    final base = duty(date, '13:00', '21:45', turn: '219',
        source: RosterSource.baseRoster);
    final allocation = duty(date, '13:37', '23:11', turn: '209',
        source: RosterSource.sevenDay);
    expect(matchesExtendedSpareTimes(allocation, base, allocation,
        payrollOn: '13:37', payrollOff: '23:11'), isTrue);
    expect(measurePayTurn(allocation, base, allocation).overtime, 49);
    expect(matchesExtendedSpareTimes(allocation, base, allocation,
        payrollOn: '13:37', payrollOff: '23:10'), isFalse);
    expect(matchesExtendedSpareTimes(allocation, base, allocation,
        payrollOn: '13:36', payrollOff: '23:11'), isFalse);
    final rest = Duty(date: date, source: RosterSource.baseRoster,
        dutyType: DutyType.restDay);
    expect(matchesExtendedSpareTimes(allocation, rest, allocation,
        payrollOn: '13:37', payrollOff: '23:11'), isFalse);
    expect(matchesExtendedSpareTimes(allocation, base.copyWith(turnNumber: '209'), allocation,
        payrollOn: '13:37', payrollOff: '23:11'), isFalse);
    final rdw = allocation.copyWith(remarks: 'Rest Day Worked (RDW)');
    expect(matchesExtendedSpareTimes(rdw, base, allocation,
        payrollOn: '13:37', payrollOff: '23:11'), isFalse);
    final short = duty(date, '13:37', '21:00');
    expect(matchesExtendedSpareTimes(short, base, short,
        payrollOn: '13:37', payrollOff: '21:00'), isFalse);
  });

  test('already allocated Spare extension matches explicit payroll overtime across midnight', () {
    final day = DateTime(2026, 12, 17);
    final base = duty(day, '15:00', '23:45', turn: 'Spare',
        source: RosterSource.baseRoster);
    final allocation = duty(day, '16:05', '00:56', turn: '213',
        source: RosterSource.fortyEightHour);
    bool matches(Duty recorded, Duty? original, Duty? booked,
        {String on = '16:05', String off = '00:50', int overtime = 6}) =>
        timesheetOvertimeBookingMatches(recorded, original, booked,
            rosteredOn: on, rosteredOff: off, workedOn: '16:05',
            workedOff: '00:56', expectedOvertime: overtime);
    expect(measurePayTurn(allocation, base, allocation).overtime, 6);
    expect(matches(allocation, base, allocation), isTrue);
    bool uncoded(Duty recorded) => matchesUncodedOvertime(recorded, base, allocation,
        rosteredOn: '16:05', rosteredOff: '00:50', workedOn: '16:05',
        workedOff: '00:56', expectedOvertime: 6);
    expect(uncoded(allocation), isTrue);
    expect(uncoded(allocation.copyWith(bookOff: '00:57')), isFalse);
    List<String> differences(Duty recorded, Duty? original, Duty? booked,
        {int overtime = 6}) => timesheetAttendanceDifferences(recorded, original, booked,
            isRdw: false, rosteredOn: '16:05', rosteredOff: '00:50',
            workedOn: '16:05', workedOff: '00:56', expectedOvertime: overtime);
    expect(differences(allocation, base, allocation), isEmpty);
    expect(differences(allocation, base, allocation, overtime: 7), isNotEmpty);
    expect(differences(allocation.copyWith(bookOff: '00:57'), base, allocation),
        contains('Worked times differ'));
    final monday = DateTime(2026, 12, 14);
    final mondayBase = duty(monday, '05:04', '13:54', turn: '205',
        source: RosterSource.baseRoster);
    final mondayWorked = mondayBase.copyWith(bookOff: '14:54');
    expect(timesheetAttendanceDifferences(mondayWorked, mondayBase, mondayBase,
        isRdw: false, rosteredOn: '05:04', rosteredOff: '13:54',
        workedOn: '05:04', workedOff: '14:54', expectedOvertime: 60), isEmpty);
    expect(matches(allocation, base, allocation, overtime: 7), isFalse);
    expect(matches(allocation, base, allocation, on: '16:04'), isFalse);
    expect(matches(allocation.copyWith(bookOff: '00:57'), base, allocation), isFalse);
    expect(matches(allocation, base.copyWith(turnNumber: '213'), allocation), isFalse);
    final confirmed = allocation.copyWith(remarks:
        withConfirmedPayrollAttendance('', 'O', plannedOn: '16:05', plannedOff: '00:49'));
    expect(matches(confirmed, base, allocation), isFalse);
    expect(matches(allocation, base, allocation.copyWith(bookOff: '00:50')), isTrue);
  });

  test('OW corroborated by RDW matches the extra hour without removing RDW', () {
    final day = DateTime(2026, 12, 14);
    final rest = Duty(date: day, source: RosterSource.baseRoster,
        dutyType: DutyType.restDay);
    final booked = duty(day, '05:04', '13:54', turn: '205',
        source: RosterSource.sevenDay);
    final worked = booked.copyWith(bookOff: '14:54');
    final pay = measurePayTurn(worked, rest, booked);
    expect(pay.restDay, isTrue);
    expect(pay.overtime, 60);
    review(Duty recorded, Duty? base, {String code = 'OW', int overtime = 60}) =>
        timesheetAttendanceReview(recorded, base, booked,
            code: code, rosteredOn: '05:04', rosteredOff: '13:54',
            workedOn: '05:04', workedOff: '14:54', expectedOvertime: overtime);
    bool uncoded(Duty recorded, int minutes) => matchesUncodedOvertime(recorded, rest, booked,
        rosteredOn: '05:04', rosteredOff: '13:54', workedOn: '05:04',
        workedOff: '14:54', expectedOvertime: minutes);
    expect(uncoded(worked, 60), isTrue);
    expect(uncoded(worked, 61), isFalse);
    expect(uncoded(worked.copyWith(bookOff: '14:55'), 60), isFalse);
    expect(review(worked, rest).differences, isEmpty);
    expect(review(worked, rest).awaiting, isNull);
    expect(review(worked, rest, overtime: 61).differences, isNotEmpty);
    expect(review(worked.copyWith(bookOff: '14:55'), rest).differences,
        contains('Worked times differ'));
    expect(review(worked, booked).awaiting, isNotNull);
    expect(review(worked, rest, code: 'O').awaiting, isNotNull);
    expect(review(worked, rest, code: 'O').differences, isEmpty);
  });

  test('Home rollover timer stays below browser delay limits after payday', () {
    final now = DateTime(2026, 12, 5, 9, 38);
    final period = PayPeriod.shownOnHome(now);
    expect(period.start, DateTime.utc(2026, 11, 29));
    expect(period.rolloverDay, DateTime.utc(2027, 1, 1));
    expect(period.homeRefreshDelay(now), const Duration(hours: 12));
    expect(period.homeRefreshDelay(now).inMilliseconds, lessThan(2147483647));
    final before = DateTime(2026, 12, 4, 23, 59, 30);
    expect(PayPeriod.shownOnHome(before).homeRefreshDelay(before),
        const Duration(seconds: 30));
    expect(period.homeRefreshDelay(DateTime(2027, 1, 1)),
        const Duration(seconds: 1));
  });

  test(
    'short spare duty has no carryover and longer allocation is counted once',
    () {
      final base = duty(
        date,
        '15:00',
        '23:45',
        source: RosterSource.baseRoster,
        turn: 'Sp',
      );
      final allocation = duty(
        date,
        '15:00',
        '00:15',
        source: RosterSource.fortyEightHour,
      );
      final longer = calculatePayTurn(
        duty(date, '15:00', '00:30'),
        base,
        allocation,
        rates,
      );
      final shorter = calculatePayTurn(
        duty(date, '15:00', '22:30'),
        base,
        allocation,
        rates,
      );
      expect(longer.baselineMinutes, 525);
      expect(longer.allocatedMinutes, 555);
      expect(longer.overtimeMinutes, 45);
      expect(shorter.overtimeMinutes, 0);
      expect(shorter.amount, 0);
    },
  );

  test('shorter allocated Spare earns overtime from booked job, not Spare guarantee', () {
    final base = duty(date, '08:00', '16:45', turn: '219', source: RosterSource.baseRoster);
    final booked = duty(date, '08:00', '16:20', turn: '209', source: RosterSource.sevenDay);
    for (final (off, expected) in [('16:10', 0), ('16:20', 0), ('16:30', 10),
        ('16:45', 25), ('17:00', 40)]) {
      final actual = booked.copyWith(bookOff: off);
      final turn = calculatePayTurn(actual, base, booked, rates);
      expect(turn.baselineMinutes, 500);
      expect(turn.overtimeMinutes, expected, reason: off);
      expect(turn.flatPay, 0);
      expect(turn.restDay, isFalse);
      expect(turn.overtimePay, expected * rates.overtime / 60);
    }
    final worked = booked.copyWith(bookOff: '17:00', remarks:
        withConfirmedPayrollAttendance('', 'O', plannedOn: '08:00', plannedOff: '16:20'));
    expect(measurePayTurn(worked, base, booked).overtime, 40);
    expect(payrollOvertimeForPay(base, 500, 540), 40);
    expect(matchesExtendedSpareTimes(worked.copyWith(remarks: ''), base, booked,
        payrollOn: '08:00', payrollOff: '17:00'), isTrue);
  });

  test('longer Spare allocation and extra time are counted once with or without payroll correction', () {
    final base = duty(date, '15:00', '23:45', turn: 'Sp', source: RosterSource.baseRoster);
    final booked = duty(date, '15:00', '00:15', turn: '209', source: RosterSource.fortyEightHour);
    final actual = booked.copyWith(bookOff: '00:30');
    expect(measurePayTurn(booked, base, booked).overtime, 30);
    expect(measurePayTurn(actual, base, booked).overtime, 45);
    expect(payrollOvertimeForPay(base, 555, 570), 45);
    final confirmed = actual.copyWith(remarks: withConfirmedPayrollAttendance('',
        'O', plannedOn: '15:00', plannedOff: '00:15'));
    expect(measurePayTurn(confirmed, base, booked).overtime, 45);
    expect(payrollOvertimeForPay(booked, 555, 570), 15);
    expect(measurePayTurn(base.copyWith(bookOff: '00:00'), base, null).overtime, 15);
  });

  test('rest-day flat pay and overtime are calculated independently', () {
    final date = DateTime(2026, 11, 2);
    final restDay = Duty(date: date, source: RosterSource.baseRoster,
      dutyType: DutyType.restDay);
    final booked = duty(date, '15:00', '01:00', source: RosterSource.fortyEightHour);
    final actual = duty(date, '15:00', '01:30');
    final turn = calculatePayTurn(actual, restDay, booked, rates);
    final estimate = PayEstimate(PayPeriod.containing(date), [turn],
      5000, 0, 0, 0, 0, '1257L');
    expect(turn.restDay, isTrue);
    expect(turn.flatPay, rates.restDay);
    expect(turn.overtimeMinutes, 30);
    expect(estimate.flatPayFor(estimate.restDays), rates.restDay);
    expect(estimate.overtimePay, rates.overtime / 2);
    expect(estimate.gross, 5000 + rates.restDay + rates.overtime / 2);

    final shortBooking = duty(date, '15:00', '16:00', source: RosterSource.sevenDay);
    expect(calculatePayTurn(shortBooking, restDay, shortBooking, rates).amount,
      rates.restDay);
    expect(calculatePayTurn(actual, restDay, null, rates).overtimeMinutes, 0);
    final earlyFinish = duty(date, '15:00', '00:45');
    expect(calculatePayTurn(earlyFinish, restDay, booked, rates).amount,
      rates.restDay);

    final edited = PayEstimate(PayPeriod.containing(date), [turn],
      5000, 0, 0, 0, 0, '1257L',
      manualOvertimeMinutes: 0, manualOvertimeRate: rates.overtime);
    expect(edited.gross, 5000 + rates.restDay);
  });

  test('confirmed payroll corrects historical classification and baseline', () {
    final day = DateTime(2026, 11, 11);
    final normal = duty(day, '04:45', '13:30');
    final allocated = duty(day, '05:16', '14:08');
    final rdw = allocated.copyWith(remarks: withConfirmedPayrollAttendance(
        'Existing notes', 'RW', plannedOn: '00:00', plannedOff: '00:00'));
    final corrected = calculatePayTurn(rdw, normal, allocated, rates);
    expect(corrected.restDay, isTrue);
    expect(corrected.overtimeMinutes, 0);
    expect(corrected.flatPay, rates.restDay);
    final rest = Duty(date: day, source: RosterSource.baseRoster, dutyType: DutyType.restDay);
    final worked = duty(day, '15:11', '01:11');
    final overtime = worked.copyWith(remarks: withConfirmedPayrollAttendance(
        'Rest Day Worked (RDW)', 'O', plannedOn: '15:11', plannedOff: '23:56'));
    final correctedOvertime = calculatePayTurn(overtime, rest, worked, rates);
    expect(correctedOvertime.restDay, isFalse);
    expect(correctedOvertime.overtimeMinutes, 75);
    expect(correctedOvertime.flatPay, 0);
    expect(confirmedPayrollBooking(overtime), (on: '15:11', off: '23:56'));
    expect(withConfirmedPayrollAttendance(rdw.remarks!, 'O',
        plannedOn: '15:11', plannedOff: '23:56'),
        'Existing notes\n[PAYROLL:O:15:11-23:56]');
  });

  test('scheduled RDW is visible in forecasts but not completed pay or worked count', () {
    final day = DateTime(2026, 12, 14);
    final allocated = duty(day, '05:04', '13:54',
        source: RosterSource.sevenDay, turn: '205');
    final rest = Duty(date: day, source: RosterSource.baseRoster,
        dutyType: DutyType.restDay);
    final turn = calculatePayTurn(allocated, rest, allocated, rates);
    expect(turn.isPayableAt(DateTime(2026, 12, 7)), isFalse);
    expect(turn.isPayableAt(DateTime(2026, 12, 14, 13, 54)), isTrue);
    final estimate = PayEstimate(PayPeriod.containing(day), [],
        5000, 0, 0, 0, 0, '1257L', scheduledRestDays: [turn]);
    expect(estimate.restDays, isEmpty);
    expect(estimate.recordedRestDays, isEmpty);
    expect(estimate.gross, 5000);
    expect(estimate.plannedRestDays, [turn]);
    expect(estimate.breakdownTurns, [turn]);
    expect(estimate.projected.gross, 5000 + rates.restDay);
    final completed = PayEstimate(PayPeriod.containing(day), [turn],
        5000, 0, 0, 0, 0, '1257L');
    expect(completed.restDays.length, 1);
    expect(completed.plannedRestDays, isEmpty);
    expect(completed.projected.gross, estimate.projected.gross);
  });

  test('rest-day pay excludes scheduled and in-progress overnight turns', () {
    final planned = calculatePayTurn(
      duty(date, '18:00', '01:00'),
      Duty(
        date: date,
        source: RosterSource.baseRoster,
        dutyType: DutyType.restDay,
      ),
      null,
      rates,
    );
    expect(planned.restDay, true);
    expect(planned.isPayableAt(DateTime(2026, 10, 26, 12)), false);
    expect(planned.isPayableAt(DateTime(2026, 10, 27, 0, 59)), false);
    expect(planned.isPayableAt(DateTime(2026, 10, 27, 1)), true);
  });

  test('overtime minutes, flat turn payments and taxable pay reconcile', () {
    final examples = [
      (6, '12:00', '20:45', '20:50'),
      (7, '12:00', '20:45', '21:50'),
      (8, '16:00', '00:45', '01:50'),
      (19, '12:00', '20:45', '21:34'),
      (24, '12:00', '20:45', '21:10'),
      (26, '12:00', '20:45', '22:32'),
    ];
    final turns = [
      for (final (day, from, plannedTo, workedTo) in examples)
        calculatePayTurn(
          duty(DateTime.utc(2026, 10, day), from, workedTo),
          null,
          duty(
            DateTime.utc(2026, 10, day),
            from,
            plannedTo,
            source: RosterSource.fortyEightHour,
          ),
          rates,
        ),
      for (final day in [12, 22, 30])
        calculatePayTurn(
          duty(DateTime.utc(2026, 10, day), '08:00', '16:45'),
          Duty(
            date: DateTime.utc(2026, 10, day),
            source: RosterSource.baseRoster,
            dutyType: DutyType.restDay,
          ),
          null,
          rates,
        ),
      calculatePayTurn(
        duty(DateTime.utc(2026, 10, 4), '16:00', '00:00'),
        null,
        null,
        rates,
      ),
    ];
    final estimate = PayEstimate(
      PayPeriod.containing(date),
      turns,
      5000,
      500,
      250,
      5,
      10,
      '1257L',
    );
    expect(turns.fold<int>(0, (sum, item) => sum + item.overtimeMinutes), 316);
    expect(payMoney(estimate.overtimePay), '£316.00');
    expect(estimate.restDays.length, 3);
    expect(estimate.sundays.length, 1);
    expect(payMoney(estimate.taxable), '£7,026.00');
    final adjusted = PayEstimate(
      estimate.period,
      turns,
      5000,
      500,
      250,
      5,
      10,
      '1257L',
      excludedRestDays: {'2026-10-12'},
    );
    expect(adjusted.recordedRestDays.length, 3);
    expect(adjusted.restDays.length, 2);
    expect(adjusted.sundays.length, 1);
    expect(payMoney(adjusted.taxable), '£6,426.00');
    final edited = PayEstimate(
      estimate.period, turns, 5000, 500, 250, 5, 10, '1257L',
      excludedRestDays: {'2026-10-12'},
      manualOvertimeMinutes: 90,
      manualOvertimeRate: 60,
    );
    expect(edited.overtimeMinutes, 90);
    expect(payMoney(edited.overtimePay), '£90.00');
    expect(payMoney(edited.taxable), '£6,200.00');
  });
}
