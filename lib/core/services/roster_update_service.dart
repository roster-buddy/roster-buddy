import 'roster_notification_text.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'printed_roster_identity.dart';
import '../models/duty_type.dart';
import '../models/duty.dart';
import '../models/roster_source.dart';
import 'duty_resolver.dart';

class RosterUpdateNotice {
  const RosterUpdateNotice(this.date, this.receivedAt, this.source, this.start, this.finish, this.turn, {this.documentId, this.needsInvestigation = false, this.dutyType = 'working', this.amendmentCode, this.kind = 'allocated'});
  final String date, source, start, finish, turn;
  final DateTime receivedAt;
  final String? documentId;
  final bool needsInvestigation;
  final String dutyType;
  final String? amendmentCode;
  final String kind;
  String get viewKey => '${documentId ?? ''}|$date|$source|${receivedAt.toUtc().toIso8601String()}';
  bool get needsRescheduling => kind == 'training_leave_conflict';
  bool get requiresManagerApproval => needsRescheduling &&
      DutySpecialism.routeRefresh.matchesSheet(amendmentCode, turn, dutyType);

  // A leave-coded daily sheet can confirm leave without arranging a new
  // date for the route refresh due on the base roster.
  static Duty? dutyForLeaveConflict(Duty? base, Duty? allocated) {
    if (allocated == null) return base;
    if (allocated.dutyType == DutyType.annualLeave && base?.isRouteRefresh == true) {
      return base;
    }
    return allocated;
  }
  String get title => needsRescheduling
      ? 'Reschedule $sheetDutyLabel on ${date.split('-').reversed.join('/')}'
      : RosterNotificationText.title(date, amendmentCode, dutyType, needsInvestigation ? 'leave_conflict' : kind);
  Duty? get rosteredDuty {
    final dateValue = DateTime.tryParse(date);
    final sourceValue = const {'10D': RosterSource.tenDay, '7D': RosterSource.sevenDay, '48HR': RosterSource.fortyEightHour}[source];
    final typeValue = const {'working': DutyType.working, 'training': DutyType.training, 'medical': DutyType.medical}[dutyType];
    final clock = RegExp(r'^(?:[01][0-9]|2[0-3]):[0-5][0-9]$');
    if (dateValue == null || sourceValue == null || typeValue == null || !clock.hasMatch(start) || !clock.hasMatch(finish)) return null;
    int minutes(String value) => int.parse(value.substring(0, 2)) * 60 + int.parse(value.substring(3));
    return Duty(date: dateValue, source: sourceValue, dutyType: typeValue,
      bookOn: start, bookOff: finish, turnNumber: turn.isEmpty ? null : turn,
      rosteredMinutes: (minutes(finish) - minutes(start) + 1440) % 1440,
      remarks: 'Allocated from uploaded $source sheet after reviewing annual leave conflict');
  }

  bool get sheetShowsWorking =>
      const {'working', 'training', 'medical'}.contains(dutyType);

  String get sheetDutyLabel {
    if (DutySpecialism.tractionTraining.matchesSheet(amendmentCode, turn, dutyType)) return 'traction training';
    if (DutySpecialism.routeRefresh.matchesSheet(amendmentCode, turn, dutyType)) return 'route refresh';
    return RosterNotificationText.label(amendmentCode, dutyType);
  }

  static bool isTrainingDuty(String? code, String? turn, String? type) =>
      type == 'training' ||
      DutySpecialism.values.any((option) => option.matchesSheet(code, turn, type));
  bool get isConfirmation => kind.endsWith('_confirmed');
  String get detail => kind == 'leave_confirmed'
      ? '$source confirms your annual leave'
      : kind.endsWith('_not_shown')
      ? '$source shows $sheetDutyLabel. Check the uploaded sheet or follow up with Rosters.'
      : const {'rest_day', 'annual_leave', 'unavailable', 'sick', 'public_holiday'}
            .contains(dutyType)
          ? source
          : RosterNotificationText.detail(source, start, finish, turn);
}

class RosterUpdateService {
  Future<List<RosterUpdateNotice>> load({DateTime? since}) async {
    final client = Supabase.instance.client;
    final user = client.auth.currentUser;
    if (user == null) return [];
    final profile = await client.from('driver_profiles')
        .select('payroll_number, roster_updates_seen_at, roster_history_start_date')
        .eq('user_id', user.id).maybeSingle();
    final payroll = profile?['payroll_number']?.toString();
    final key = PrintedRosterIdentity.payrollKey(payroll);
    if (key == null) return [];
    final cutoff = since ?? DateTime.now().subtract(const Duration(days: 30));
    final historyStart = profile?['roster_history_start_date'] as String?;
    final query = client.from('document_duties')
        .select('duty_date, source, payroll_number, duty_type, document_id, book_on, book_off, turn_number, amendment_code, created_at, roster_documents!inner(processing_status)')
        .eq('roster_documents.processing_status', 'processed')
        .like('payroll_number', '%$key')
        .inFilter('source', ['10_day', '7_day', '48_hour'])
        .gt('created_at', cutoff.toUtc().toIso8601String());
    final rows = await (historyStart == null
        ? query
        : query.gte('duty_date', historyStart))
        .order('created_at', ascending: false);
    final dates = rows.map((row) => DateTime.tryParse(row['duty_date']?.toString() ?? ''))
        .whereType<DateTime>().toList()..sort();
    final annualLeaveDates = <String>{};
    final manualLeaveDates = <String>{};
    final manualSpecialisms = <String, DutySpecialism>{};
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final upcomingEnd = DateTime(now.year, now.month, now.day + 42);
    final start = dates.isNotEmpty && dates.first.isBefore(today) ? dates.first : today;
    final end = dates.isNotEmpty && dates.last.isAfter(upcomingEnd) ? dates.last : upcomingEnd;
    Map<String, Duty> base = {};
    Map<String, Duty> allocated = {};
    final scheduledConflicts = <RosterUpdateNotice>[];
    {
      final resolved = await DutyResolver().getResolvedDutiesForRange(start, end,
        onRosterVersions: (baseDuties, allocatedDuties) {
          base = baseDuties;
          allocated = allocatedDuties;
        }, onRecordedLeaveDates: annualLeaveDates.addAll);
      for (final entry in resolved.entries) {
        final duty = entry.value;
        if (duty.recordedSpecialism case final specialism? when duty.source == RosterSource.manual) {
          manualSpecialisms[entry.key] = specialism;
        }
        if (duty.dutyType == DutyType.annualLeave || annualLeaveDates.contains(entry.key)) {
          annualLeaveDates.add(entry.key);
          final scheduled = RosterUpdateNotice.dutyForLeaveConflict(
              duty.source == RosterSource.manual && duty.recordedSpecialism != null
                  ? duty : base[entry.key], allocated[entry.key]);
          if (scheduled != null && !scheduled.date.isBefore(today) &&
              (scheduled.recordedSpecialism != null || RosterUpdateNotice.isTrainingDuty(
                scheduled.amendmentCode, scheduled.turnNumber, scheduled.dutyType.name,
              ))) {
            const labels = {RosterSource.baseRoster: 'Base roster', RosterSource.tenDay: '10D',
              RosterSource.sevenDay: '7D', RosterSource.fortyEightHour: '48HR'};
            scheduledConflicts.add(RosterUpdateNotice(
              entry.key, today, labels[scheduled.source] ?? 'Roster',
              scheduled.bookOn ?? '—', scheduled.bookOff ?? '—', scheduled.turnNumber ?? '',
              needsInvestigation: true, dutyType: scheduled.dutyType.name,
              amendmentCode: switch (scheduled.recordedSpecialism) {
                DutySpecialism.routeRefresh => 'RR',
                DutySpecialism.tractionTraining => 'TT',
                null => scheduled.amendmentCode,
              }, kind: 'training_leave_conflict',
            ));
          }
          if (duty.source == RosterSource.manual && duty.dutyType == DutyType.annualLeave) {
            manualLeaveDates.add(entry.key);
          }
        }
      }
    }
    if (dates.isNotEmpty) {
      final granted = await client.from('annual_leave_requests').select('leave_date')
          .eq('user_id', user.id).eq('status', 'granted')
          .gte('leave_date', dates.first.toIso8601String().substring(0, 10))
          .lte('leave_date', dates.last.toIso8601String().substring(0, 10));
      for (final row in granted) { annualLeaveDates.add(row['leave_date'] as String); }
    }
    final events = await client.from('roster_push_events')
        .select('document_id, duty_date, kind').eq('user_id', user.id)
        .gt('created_at', cutoff.toUtc().toIso8601String())
        .order('created_at', ascending: true);
    final kinds = <String, String>{
      for (final event in events)
        '${event['document_id']}|${event['duty_date']}': event['kind'] as String,
    };
    final viewed = await client.from('roster_update_views').select('notice_key')
        .eq('user_id', user.id)
        .gt('received_at', cutoff.toUtc().toIso8601String());
    final notices = fromRows(rows, viewedKeys: viewed.map((row) => row['notice_key'] as String).toSet(), payrollNumber: payroll, since: cutoff, annualLeaveDates: annualLeaveDates, manualLeaveDates: manualLeaveDates, manualSpecialisms: manualSpecialisms, eventKinds: kinds, seenAt: DateTime.tryParse(profile?['roster_updates_seen_at']?.toString() ?? ''));
    final existingConflicts = notices.where((n) => n.needsRescheduling).map((n) => n.date).toSet();
    return [...notices, ...scheduledConflicts.where((n) => !existingConflicts.contains(n.date))]
      ..sort((a, b) => b.receivedAt.compareTo(a.receivedAt));
  }

  Future<void> markViewed(List<RosterUpdateNotice> viewed) async {
    final updates = viewed.where((notice) => !notice.needsInvestigation).toList();
    if (updates.isEmpty) return;
    final client = Supabase.instance.client;
    final user = client.auth.currentUser;
    if (user == null) throw StateError('Sign in to mark updates viewed.');
    await client.from('roster_update_views').upsert([
      for (final notice in updates)
        {'user_id': user.id, 'notice_key': notice.viewKey,
         'received_at': notice.receivedAt.toUtc().toIso8601String()},
    ], onConflict: 'user_id,notice_key', ignoreDuplicates: true);
  }

  static List<RosterUpdateNotice> fromRows(List<Map<String, dynamic>> rows, {
    required String? payrollNumber, required DateTime since,
    Set<String> annualLeaveDates = const {},
    Set<String> manualLeaveDates = const {},
    Map<String, DutySpecialism> manualSpecialisms = const {},
    Map<String, String> eventKinds = const {},
    DateTime? seenAt,
    Set<String> viewedKeys = const {},
  }) {
    final notices = <String, RosterUpdateNotice>{};
    final latestByDate = <String, RosterUpdateNotice>{};
    const labels = {'10_day': '10D', '7_day': '7D', '48_hour': '48HR'};
    const priority = {'10D': 1, '7D': 2, '48HR': 3};
    const nonLeaveTypes = {
      'working', 'training', 'medical', 'rest_day', 'sick',
      'unavailable', 'public_holiday',
    };
    String clock(dynamic value) {
      final text = value?.toString() ?? '';
      return text.length >= 5 ? text.substring(0, 5) : '—';
    }
    for (final row in rows) {
      if (!PrintedRosterIdentity.payrollMatches(row['payroll_number']?.toString(), payrollNumber)) continue;
      final received = DateTime.tryParse(row['created_at']?.toString() ?? '');
      final date = row['duty_date']?.toString() ?? '';
      final source = labels[row['source']];
      if (received == null || !received.isAfter(since) || source == null || DateTime.tryParse(date) == null) continue;
      final type = row['duty_type']?.toString();
      final manualLeave = manualLeaveDates.contains(date);
      final specialism = manualSpecialisms[date];
      final code = row['amendment_code']?.toString();
      final turn = row['turn_number']?.toString() ?? '';
      final specialismKind = specialism == null ? null
          : specialism.matchesSheet(code, turn, type)
              ? '${specialism.noticeKey}_confirmed'
              : type != null && type != 'unknown' ? '${specialism.noticeKey}_not_shown' : null;
      final trainingConflict = (annualLeaveDates.contains(date) || manualLeave) &&
          RosterUpdateNotice.isTrainingDuty(code, turn, type);
      final notice = RosterUpdateNotice(date, received, source, clock(row['book_on']), clock(row['book_off']), turn,
        documentId: row['document_id']?.toString(),
        dutyType: type ?? 'working',
        amendmentCode: code,
        kind: trainingConflict ? 'training_leave_conflict' : manualLeave && type == 'annual_leave'
            ? 'leave_confirmed'
            : specialismKind ?? eventKinds['${row['document_id']}|$date'] ?? 'allocated',
        needsInvestigation: trainingConflict || (manualLeave
            ? nonLeaveTypes.contains(type)
            : annualLeaveDates.contains(date) &&
                const {'working', 'training', 'medical'}.contains(type)),
      );
      bool takesPrecedence(RosterUpdateNotice? previous) => previous == null ||
          priority[source]! > priority[previous.source]! ||
          (source == previous.source && received.isAfter(previous.receivedAt));

      if (takesPrecedence(latestByDate[date])) latestByDate[date] = notice;
      final key = manualLeave || specialism != null ? date : '$date|$source';
      if (takesPrecedence(notices[key])) notices[key] = notice;
    }
    return notices.values.where((notice) =>
        !notice.needsRescheduling || identical(latestByDate[notice.date], notice))
      .where((notice) => notice.needsInvestigation ||
        !((seenAt != null && !notice.receivedAt.isAfter(seenAt)) ||
          viewedKeys.contains(notice.viewKey))).toList()..sort((a, b) => b.receivedAt.compareTo(a.receivedAt));
  }
}
