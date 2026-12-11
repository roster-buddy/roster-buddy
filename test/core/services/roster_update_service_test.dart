import 'package:roster_buddy/core/models/duty.dart';
import 'package:roster_buddy/core/models/duty_type.dart';
import 'package:roster_buddy/core/models/roster_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roster_buddy/core/services/roster_update_service.dart';

void main() {
  Map<String, dynamic> row(String payroll, String at, {String source = '7_day'}) => {
    'payroll_number': payroll, 'created_at': at, 'source': source,
    'duty_date': '2026-11-05', 'book_on': '16:53:00',
    'book_off': '01:11:00', 'turn_number': '213',
  };
  test('notices include only own unseen amendment rows and keep the newest duplicate', () {
    final notices = RosterUpdateService.fromRows([
      row('2319', '2026-11-02T10:00:00Z'),
      row('52319', '2026-11-02T11:00:00Z'),
      row('2320', '2026-11-02T12:00:00Z'),
      row('2319', '2026-11-01T10:00:00Z'),
      row('2319', '2026-11-02T12:00:00Z', source: 'base_roster'),
    ], payrollNumber: '52319', since: DateTime.utc(2026, 11, 2));
    expect(notices, hasLength(1));
    expect(notices.single.receivedAt, DateTime.utc(2026, 11, 2, 11));
    expect(notices.single.detail, '7D 1653–0111 T213');
  });
  test('plain rest days do not display stale clocks; printed RDW does', () {
    final input = row('2319', '2026-11-02T11:00:00Z');
    RosterUpdateNotice notice(String type, {String? code}) =>
        RosterUpdateService.fromRows(
          [{...input, 'duty_type': type, 'amendment_code': code}],
          payrollNumber: '52319',
          since: DateTime.utc(2026, 11, 2),
        ).single;

    expect(notice('rest_day').detail, '7D');
    expect(notice('working', code: 'RDW').detail, '7D 1653–0111 T213');
    expect(notice('working', code: 'RDW').title,
        'Rest-day working allocated on 5/11/26');
  });

  test('seen or invalid identifiers do not create another alert', () {
    final notices = RosterUpdateService.fromRows([
      row('2319', '2026-11-02T11:00:00Z'),
      row('319', '2026-11-02T12:00:00Z'),
    ], payrollNumber: '52319', since: DateTime.utc(2026, 11, 2, 11));
    expect(notices, isEmpty);
  });
  test('every amendment source warns for work on recorded leave and retains its document link', () {
    final rows = [
      for (final source in ['10_day', '7_day', '48_hour'])
        {...row('2319', '2026-11-02T12:00:00Z', source: source),
          'duty_type': 'working', 'document_id': 'sheet-$source'},
    ];
    final notices = RosterUpdateService.fromRows(rows, payrollNumber: '52319',
      since: DateTime.utc(2026, 11, 2), annualLeaveDates: {'2026-11-05'});
    expect(notices, hasLength(3));
    expect(notices.every((n) => n.needsInvestigation && n.documentId != null), isTrue);
  });
  test('a leave-coded sheet or a day without recorded leave does not raise a conflict', () {
    final leave = {...row('2319', '2026-11-02T12:00:00Z'), 'duty_type': 'annual_leave'};
    expect(RosterUpdateService.fromRows([leave], payrollNumber: '52319',
      since: DateTime.utc(2026, 11, 2), annualLeaveDates: {'2026-11-05'}).single.needsInvestigation, isFalse);
    expect(RosterUpdateService.fromRows([{...leave, 'duty_type': 'working'}], payrollNumber: '52319',
      since: DateTime.utc(2026, 11, 2)).single.needsInvestigation, isFalse);
  });

  test('manual leave checks all three amendment sources', () {
    for (final source in ['10_day', '7_day', '48_hour']) {
      final sheet = row('2319', '2026-11-02T12:00:00Z', source: source);
      RosterUpdateNotice notice(String type) => RosterUpdateService.fromRows(
        [{...sheet, 'duty_type': type}],
        payrollNumber: '52319',
        since: DateTime.utc(2026, 11, 2),
        manualLeaveDates: {'2026-11-05'},
      ).single;

      expect(notice('annual_leave').title, 'Annual leave confirmed on 5/11/26');
      expect(notice('annual_leave').needsInvestigation, isFalse);
      for (final type in ['working', 'rest_day']) {
        expect(notice(type).title, 'Annual leave not shown on 5/11/26');
        expect(notice(type).needsInvestigation, isTrue);
      }
      expect(notice('unknown').needsInvestigation, isFalse);
    }
  });

  test('the highest-priority amendment settles an older manual leave conflict', () {
    final notices = RosterUpdateService.fromRows([
      {...row('2319', '2026-11-02T12:00:00Z', source: '7_day'),
        'duty_type': 'working'},
      {...row('2319', '2026-11-02T11:00:00Z', source: '48_hour'),
        'duty_type': 'annual_leave'},
    ], payrollNumber: '52319', since: DateTime.utc(2026, 11, 2),
       manualLeaveDates: {'2026-11-05'});
    expect(notices.single.source, '48HR');
    expect(notices.single.kind, 'leave_confirmed');
  });

  test('manual specialisms confirm only a matching code or recognised turn', () {
    for (final source in ['10_day', '7_day', '48_hour']) {
      final sheet = {...row('2319', '2026-11-02T12:00:00Z', source: source),
        'duty_type': 'training'};
      RosterUpdateNotice notice(DutySpecialism option, Map<String, dynamic> changes) =>
        RosterUpdateService.fromRows(
          [{...sheet, ...changes}], payrollNumber: '52319',
          since: DateTime.utc(2026, 11, 2),
          manualSpecialisms: {'2026-11-05': option},
        ).single;
      expect(notice(DutySpecialism.routeRefresh, {'turn_number': '221'}).kind,
        'route_refresh_confirmed');
      expect(notice(DutySpecialism.tractionTraining, {'amendment_code': 'TT'}).kind,
        'traction_training_confirmed');
      expect(notice(DutySpecialism.tractionTraining, {'amendment_code': 'TC'}).kind,
        'traction_training_not_shown');
    }
  });

  test('RR on block or floating/manual leave always requires manager authorisation', () {
    for (final turn in ['221', '222', '223', '224', '225', '226']) {
      final sheet = {...row('2319', '2026-11-02T12:00:00Z'), 'turn_number': turn, 'duty_type': 'working'};
      for (final manual in [true, false]) {
        final notice = RosterUpdateService.fromRows([sheet], payrollNumber: '52319',
          since: DateTime.utc(2026, 11, 2),
          annualLeaveDates: manual ? {} : {'2026-11-05'},
          manualLeaveDates: manual ? {'2026-11-05'} : {}).single;
        expect(notice.requiresManagerApproval, isTrue);
        expect(notice.needsRescheduling, isTrue);
        expect(notice.detail, contains('RR'));
      }
    }
    final base = Duty(date: DateTime(2026, 11, 5), source: RosterSource.baseRoster,
      dutyType: DutyType.working, turnNumber: '226');
    final leave = Duty(date: base.date, source: RosterSource.fortyEightHour,
      dutyType: DutyType.annualLeave);
    expect(RosterUpdateNotice.dutyForLeaveConflict(base, leave), base);
  });

  test('training on leave asks for rescheduling and a later sheet can resolve it', () {
    final training = {...row('2319', '2026-11-02T12:00:00Z'),
      'duty_type': 'training', 'amendment_code': 'TC'};
    List<RosterUpdateNotice> notices(List<Map<String, dynamic>> rows) =>
      RosterUpdateService.fromRows(rows, payrollNumber: '52319',
        since: DateTime.utc(2026, 11, 2), annualLeaveDates: {'2026-11-05'});
    expect(notices([training]).single.needsRescheduling, isTrue);
    expect(notices([training, {...training, 'source': '48_hour',
      'duty_type': 'annual_leave', 'amendment_code': 'ALD'}])
        .any((notice) => notice.needsRescheduling), isFalse);
  });

  test('allocating a conflict retains the sheet type, turn and overnight hours', () {
    final notice = RosterUpdateNotice('2026-11-05', DateTime.utc(2026, 11, 2), '7D',
      '16:53', '01:11', '213', dutyType: 'training');
    final duty = notice.rosteredDuty!;
    expect(duty.date, DateTime(2026, 11, 5));
    expect(duty.dutyType, DutyType.training);
    expect(duty.turnNumber, '213');
    expect(duty.bookOn, '16:53');
    expect(duty.bookOff, '01:11');
    expect(duty.rosteredMinutes, 498);
    expect(RosterUpdateNotice('2026-11-05', DateTime.utc(2026, 11, 2), '7D',
      '—', '01:11', '213').rosteredDuty, isNull);
  });

  test('notice keeps the code label and server change kind', () {
    final notices = RosterUpdateService.fromRows([{
      ...row('2319', '2026-11-02T12:00:00Z'),
      'document_id': 'sheet', 'duty_type': 'training', 'amendment_code': 'TS',
    }], payrollNumber: '52319', since: DateTime.utc(2026, 11, 2),
      eventKinds: {'sheet|2026-11-05': 'changed'});
    expect(notices.single.title, 'Safety brief updated on 5/11/26');
    expect(notices.single.detail, '7D 1653–0111 T213');
  });

  test('viewed routine updates stay cleared but new updates and conflicts remain', () {
    final result = RosterUpdateService.fromRows([
      {...row('2319', '2026-11-02T10:00:00Z'), 'duty_date': '2026-11-03', 'duty_type': 'working'},
      {...row('2319', '2026-11-02T11:00:00Z'), 'duty_date': '2026-11-04', 'duty_type': 'working'},
      {...row('2319', '2026-11-02T12:00:00Z'), 'duty_date': '2026-11-05', 'duty_type': 'working'},
    ], payrollNumber: '52319', since: DateTime.utc(2026,11,1),
      seenAt: DateTime.utc(2026,11,2,11), annualLeaveDates: {'2026-11-03'});
    expect(result.map((notice) => notice.date), ['2026-11-05', '2026-11-03']);
    expect(result.last.needsInvestigation, isTrue);
  });


  test('viewing the newest update leaves older unopened dates and conflicts', () {
    final rows = [
      {...row('2319', '2026-11-02T09:00:00Z'), 'duty_type': 'working'},
      {...row('2319', '2026-11-02T12:00:00Z'), 'duty_type': 'working'},
      {...row('2319', '2026-11-02T10:00:00Z'), 'duty_date': '2026-11-04', 'duty_type': 'working'},
      {...row('2319', '2026-11-02T11:00:00Z'), 'duty_date': '2026-11-03', 'duty_type': 'working'},
    ];
    final since = DateTime.utc(2026,11,1);
    final all = RosterUpdateService.fromRows(rows, payrollNumber: '52319',
      since: since, annualLeaveDates: {'2026-11-03'});
    final remaining = RosterUpdateService.fromRows(rows, payrollNumber: '52319',
      since: since, annualLeaveDates: {'2026-11-03'},
      viewedKeys: all.where((n) => n.date != '2026-11-04').map((n) => n.viewKey).toSet());
    expect(remaining.map((n) => n.date), ['2026-11-03', '2026-11-04']);
    expect(remaining.first.needsInvestigation, isTrue);
  });
}
