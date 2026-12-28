import 'package:file_picker/file_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/formatters/roster_date_format.dart';
import '../../core/models/duty.dart';
import '../../core/models/duty_type.dart';
import '../../core/services/duty_resolver.dart';
import '../../core/services/driver_email_identity.dart';
import '../../core/services/manual_duty_service.dart';
import 'pay_store.dart';
import 'roster_pay.dart';
import 'timesheet_overtime_rows.dart';
import 'timesheet_review_layout.dart';
import 'timesheet_evidence_store.dart';
import '../smart_scan/smart_scan_local_engine.dart';
import '../smart_scan/smart_scan_page_text_reconstructor.dart';
import '../smart_scan/smart_scan_result.dart';

bool timesheetAbsenceMatches(String code, DutyType type, {required bool zeroTimes,
    String? remarks}) =>
    switch (code) {
      'AL' => type == DutyType.annualLeave,
      'BH' => type == DutyType.publicHoliday,
      'ND' => zeroTimes && (type == DutyType.restDay || type == DutyType.unavailable ||
          (type == DutyType.annualLeave &&
              isTimesheetBlockLeave(remarks))),
      _ => false,
    };

// Block leave covers the whole week. Payroll shows AL on the four duty
// days and ND on days off, irrespective of the original base shifts.
bool isTimesheetBlockLeave(String? remarks) {
  final label = (remarks ?? '').trim().toLowerCase();
  if (label.contains('floating')) return false;
  return label.contains('block annual leave') || label.contains('block leave') ||
      label == 'aw';
}

class OvertimeTimesheetSection extends StatefulWidget {
  const OvertimeTimesheetSection({
    required this.userId,
    required this.refreshVersion,
    this.showUploadWhenEmpty = false,
    this.actionsOnly = false,
    this.initialScanPages,
    super.key,
  });

  final String userId;
  final int refreshVersion;
  final bool showUploadWhenEmpty;
  final bool actionsOnly;
  final List<SmartScanResult>? initialScanPages;

  @override
  State<OvertimeTimesheetSection> createState() => _OvertimeTimesheetSectionState();
}

typedef _OvertimeEntry = ({
  Duty duty, Duty booking, String source, int minutes, String signature,
  int? amendedMinutes, DateTime? deferredUntil, bool managerFollowUp,
});

class _OvertimeTimesheetSectionState extends State<OvertimeTimesheetSection> {
  final _prefs = SharedPreferencesAsync();
  final _saving = <String>{};
  final _confirmed = <String>{};
  late Future<List<_OvertimeEntry>> _entries = _load();
  bool _scanning = false;
  String? _savedReviewError;
  Map<String, TimesheetDayEvidence> _evidence = {};
  TimesheetEvidenceStore get _evidenceStore => TimesheetEvidenceStore(widget.userId);
  String? _scanSummary;
  bool _checkedScan = false;
  bool _uploaded = false;
  String? _scanInfo;
  List<SmartScanResult>? _rescanned;
  Set<String> _recovered = {};
  List<TimesheetAttendanceRow> _payrollRows = [];
  Map<String, String> _payrollStatuses = {};
  Map<String, Duty> _scanBase = {};
  Map<String, Duty> _scanAllocated = {};
  Map<String, Duty> _scanDuties = {};
  final _discrepancies = <String>{};
  bool _rosterChecked = false;
  List<String> _unreadAttendanceDates = [];
  List<String> _matchedSpareDates = [];
  List<String> _matchedNormalDates = [];
  List<String> _unclearNormalDates = [];
  Map<String, ({String on, String off})> _readPlanned = {};

  Widget _matchedSpareCard(String date) {
    final duty = _scanDuties[date]!;
    final pay = measurePayTurn(duty, _scanBase[date], _scanAllocated[date]);
    final planned = _readPlanned[date]!;
    return TimesheetReviewCard(
      key: ValueKey('spare-$date'),
      date: DateTime.parse(date),
      status: 'Spare times match · ${pay.overtime} min overtime',
      group: TimesheetReviewGroup.resolved,
      comparisons: const [],
      details: [
        Text('Timesheet: ${planned.on}–${planned.off}'),
        Text('Roster Buddy: ${_span(duty)}'),
        Text('Spare overtime: ${pay.overtime} min'),
        const Text('Shift times match. A separate O code is not required for extended Spare allocations. Payment has not been verified.'),
      ],
    );
  }

  final _manualChecks = <String>{};

  Future<void> _verifyOriginal(String date, String value) async {
    final owner = widget.userId;
    final original = _evidence;
    final yes = await showDialog<bool>(context: context, builder: (ctx) =>
      AlertDialog(title: Text(displayDate(DateTime.parse(date))),
        content: Text('Check the original timesheet. Does it show $value on this date? This confirms only this comparison. Your roster and pay stay unchanged.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep for review')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Yes, I checked')),
        ]));
    if (yes != true || !mounted || owner != widget.userId ||
        _scanning || !identical(original, _evidence)) return;
    setState(() {
      _manualChecks.add(date);
      _unclearNormalDates.remove(date);
      _matchedNormalDates.add(date);
    });
    try {
      await _evidenceStore.removeVerified(original,{date});
    } catch (_) {
      if (mounted) _notice('Confirmed for this review only. Could not clear the saved alert.');
    }
  }

  Widget _normalDayCard(String date, {required bool matched}) {
    final rostered = _readPlanned[date];
    final duty = _scanDuties[date];
    final codes = _evidence[date]?.codes ?? <String>{};
    final label = codes.isEmpty ? null : codes.map((c) =>
        const {'BH':'Bank holiday', 'ND':'No duties', 'AL':'Annual leave'}[c] ?? c).join(' / ');
    final leaveND = codes.length == 1 && codes.contains('ND') &&
        duty?.dutyType == DutyType.annualLeave;
    final manual = _manualChecks.contains(date);
    final check = !matched && _rosterChecked && duty != null && codes.isEmpty &&
        (_evidence[date]?.planned.length ?? 0) <= 1
        ? duty.dutyType == DutyType.annualLeave ? 'AL (annual leave)'
        : duty.dutyType == DutyType.publicHoliday ? 'BH (bank holiday)'
        : duty.dutyType.countsAsWorking && duty.hasTimes && rostered == null &&
            dutyFinishedAt(duty, DateTime.now()) &&
            !measurePayTurn(duty, _scanBase[date], _scanAllocated[date]).restDay &&
            measurePayTurn(duty, _scanBase[date], _scanAllocated[date]).overtime == 0
            ? '${_span(duty)} with no additional attendance' : null : null;
    final times = rostered == null ? 'Unclear scan' :
        '${rostered.on}–${rostered.off}';
    return TimesheetReviewCard(
      key: ValueKey('normal-$date'),
      date: DateTime.parse(date),
      status: manual ? 'Checked manually · ${_span(duty)}' : leaveND ? (matched ? 'Block leave · no duties'
          : 'No duties · check annual leave') : label != null ? (matched ? (label == 'No duties' ? 'No duties · matched' : '$label matches') : '$label · check roster')
          : matched ? 'Shift times match' : rostered == null ? 'Times unclear · check original' : 'Rostered times need checking',
      group: matched ? TimesheetReviewGroup.resolved : TimesheetReviewGroup.awaiting,
      comparisons: matched ? const [] : [
        (label: 'Timesheet', value: label ?? times),
        (label: 'Roster Buddy', value: _span(duty)),
      ],
      details: [
        if (label != null) Text('Timesheet: $label'),
        Text('Timesheet rostered: $times'),
        Text('Roster Buddy: ${_span(duty)}'),
        if (check != null)
          OutlinedButton(onPressed: _scanning ? null : () => _verifyOriginal(date, check),
              child: Text('Check $check against original')),
        if (leaveND && !matched)
          Text('Base roster — ${_span(_scanBase[date])} · Allocation — ${_span(_scanAllocated[date])}'),
        if (manual)
          const Text('You confirmed this against the original sheet. The scan itself was incomplete.')
        else if (leaveND)
          Text(matched ? 'Roster Buddy covers the whole block week. Payroll records annual leave on the four duty days and no duties (ND) on days off.'
              : 'The sheet records no duties (ND). Check whether this was a day off or should have been recorded as annual leave (AL).')
        else
        Text(matched && label != null ? 'Absence code matches the roster.'
            : matched ? 'Shift times match; payroll payment has not been verified.'
            : 'Check the original sheet and roster. No payroll discrepancy has been established.'),
      ],
    );
  }

  Widget _unreadAttendanceCard(String date, List<_OvertimeEntry> local) {
    final planned = _readPlanned[date];
    final duty = _scanDuties[date];
    final pay = duty == null ? null : measurePayTurn(duty, _scanBase[date], _scanAllocated[date]);
    final isRdw = pay?.restDay == true;
    final isSpare = _scanBase[date]?.isSpare == true;
    final timesMatch = planned != null && duty != null &&
        planned.on == duty.bookOn && planned.off == duty.bookOff;
    return TimesheetReviewCard(
      key: ValueKey('unread-$date'),
      date: DateTime.parse(date),
      status: isRdw ? 'RDW payment not confirmed' : 'Overtime not confirmed',
      group: TimesheetReviewGroup.awaiting,
      comparisons: [
        (label: 'Timesheet', value: isRdw ? 'No RW code recognised' :
            planned == null ? 'No separate entry' : '${planned.on}–${planned.off}'),
        (label: 'Roster Buddy', value: pay == null ? 'No entry' :
            pay.restDay ? 'Rest-day working' : '${pay.overtime} min overtime'),
      ],
      details: [
        if (isRdw) ...[
          Text(timesMatch
              ? 'Shift times match, but Roster Buddy records a rest day worked. No RW code was recognised on the timesheet.'
              : 'Roster Buddy records a rest day worked, but no RW code was recognised. Check the shift times and classification.'),
          if (planned != null) Text('Timesheet planned: ${planned.on}–${planned.off}'),
          const Text('Check that the RDW allowance has been included. This does not prove payment is missing.'),
        ] else if (isSpare)
          const Text('Extended Spare shifts do not need an O code if the full shift times match. Check the original timesheet for any difference in times.')
        else
          const Text('No overtime code was recognised. Check the original timesheet before querying payment.'),
        const SizedBox(height: 8),
        Text(_rosterText(date)),
        for (final entry in local) _localReviewButton(entry),
      TextButton.icon(
        icon: const Icon(Icons.email_outlined),
        label: Text(isRdw ? 'Query RDW payment with manager' : 'Query overtime with manager'),
        onPressed: () async {
          final verified = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Check the original timesheet'),
              content: Text(isRdw
                  ? 'Have you checked that this was a rest day worked and the original timesheet does not show an RW code?'
                  : 'Have you checked the original timesheet for the expected overtime entry?'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Not yet')),
                FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Yes, open email')),
              ],
            ),
          );
          if (verified == true && mounted) {
            await _emailManager('${displayDate(DateTime.parse(date))}\n' +
                (isRdw ? 'Timesheet: no separate RW code (checked against original). Please confirm the RDW allowance.\n'
                : 'Timesheet: no separate overtime entry (checked against original). Please confirm payment.\n') +
                (planned == null ? '' : 'Timesheet planned: ${planned.on}–${planned.off}\n') +
                'Roster Buddy:\n${_rosterText(date)}');
          }
        },
      ),

      ],
    );
  }

  String _rowId(TimesheetAttendanceRow row) =>
      '${row.date}|${row.type}|${row.plannedOn}|${row.plannedOff}|${row.workedOn}|${row.workedOff}';

  String _span(Duty? duty) {
    if (duty == null) return 'No entry';
    if (!duty.dutyType.countsAsWorking) {
      return switch (duty.dutyType) {
        DutyType.restDay => 'Rest day',
        DutyType.publicHoliday => 'Bank holiday',
        DutyType.annualLeave => 'Annual leave',
        DutyType.unavailable => 'Unavailable',
        DutyType.sick => 'Sick leave',
        _ => 'Unknown',
      };
    }
    return duty.hasTimes ? '${duty.bookOn}–${duty.bookOff}' : 'Working — times unavailable';
  }

  int _payrollOvertime(TimesheetAttendanceRow row, Duty? base) =>
      payrollOvertimeForPay(base, timesheetDuration(row.plannedOn, row.plannedOff),
          timesheetDuration(row.workedOn, row.workedOff));

  String _payrollText(TimesheetAttendanceRow row) =>
      'Rostered: ${row.type == 'RW' ? 'Rest day (00:00–00:00)' : '${row.plannedOn}–${row.plannedOff}'}\n'
      'Worked: ${row.workedOn}–${row.workedOff}\n'
      '${row.type == 'RW' ? 'Attendance: RW — rest-day working' : row.type == 'OW' ? 'Attendance: OW · Additional overtime: ${timesheetExtraMinutes(row)} min' : 'Attendance: ${row.type} · Overtime on sheet: ${timesheetExtraMinutes(row)} min'}'
      '${row.type != 'RW' && _payrollOvertime(row, _scanBase[row.date]) != timesheetExtraMinutes(row) ? '\nTotal including Spare allocation: ${_payrollOvertime(row, _scanBase[row.date])} min' : ''}';

  String _rosterText(String date) {
    if (!_rosterChecked) return 'Roster lookup unavailable';
    final duty = _scanDuties[date];
    final base = _scanBase[date];
    final allocated = _scanAllocated[date];
    if (duty == null) return 'No Roster Buddy entry for this date';
    final pay = measurePayTurn(duty, base, allocated);
    final confirmedBooking = confirmedPayrollBooking(duty);
    return 'Base: ${_span(base)}\n'
        'Booked: ${_span(allocated ?? base)}\n'
        '${confirmedBooking == null ? '' : 'Confirmed payroll baseline: ${confirmedBooking.on}–${confirmedBooking.off}\n'}'
        'Recorded: ${_span(duty)}\n'
        'Overtime: ${pay.overtime} min · RDW: ${pay.restDay ? 'Yes' : 'No'}'
        '${duty.rawText == 'edited_times' ? '' : '\nRecorded times may be rostered rather than manually confirmed.'}';
  }

  Future<bool> _emailManager(String details) async {
    String? address;
    try {
      address = await managerEmailForAction(context);
    } catch (_) {
      _notice('Could not save or load your manager email address.');
      return false;
    }
    if (address == null || !mounted) return false;
    var identity = '';
    try { identity = await driverNumberEmailLine(); } catch (_) { /* Optional identity. */ }
    if (!mounted) return false;
    final body = 'Hi,\n\nPlease could you check the following discrepancies between my payroll timesheet and my Roster Buddy records?\n\n'
        '$details\n\nCould you confirm which entries are correct and arrange any necessary amendments?\n\nThanks'
        '${identity.isEmpty ? '' : '\n$identity'}';
    final uri = Uri.parse('mailto:$address?subject=${Uri.encodeComponent('Timesheet discrepancies')}&body=${Uri.encodeComponent(body)}');
    try {
      if (await launchUrl(uri, webOnlyWindowName: '_self')) return true;
      _notice('Could not open your email app.');
    } catch (_) {
      _notice('Could not open your email app.');
    }
    return false;
  }

  String _emailDetails(TimesheetAttendanceRow row) =>
      '${displayDate(DateTime.parse(row.date))}\nTimesheet:\n${_payrollText(row)}\n'
      'Roster Buddy:\n${_rosterText(row.date)}\n'
      'Difference: ${_payrollStatuses[_rowId(row)] ?? 'Review required'}';

  final _updatingDates = <String>{};
  final _updatedRows = <String>{};

  bool _canUpdate(TimesheetAttendanceRow row) {
    final duty = _scanDuties[row.date];
    // OW must not overwrite an existing RDW until its payroll-code meaning
    // is confirmed. Also protect older scans where OW was stored as O.
    if (row.type == 'OW' || (row.type != 'RW' && duty != null &&
        measurePayTurn(duty, _scanBase[row.date], _scanAllocated[row.date]).restDay)) return false;
    if (!_rosterChecked ||
        (!_discrepancies.contains(_rowId(row)) &&
            !(row.type == 'O?' && _payrollStatuses[_rowId(row)] == 'Overtime code unclear — check original')) ||
        _payrollRows.where((other) => other.date == row.date).length != 1 ||
        duty == null || _updatedRows.contains(_rowId(row)) ||
        duty.date.weekday == DateTime.sunday ||
        !dutyFinishedAt(duty.copyWith(bookOn: row.workedOn, bookOff: row.workedOff), DateTime.now())) return false;
    return duty.dutyType.countsAsWorking ||
        (row.type == 'RW' && duty.dutyType == DutyType.restDay);
  }

  Future<void> _updateRecordedDuty(TimesheetAttendanceRow row) async {
    if (!_canUpdate(row) || !_updatingDates.add(row.date)) return;
    setState(() {});
    var persisted = false;
    try {
      Map<String, Duty> base = {};
      Map<String, Duty> allocated = {};
      final date = DateTime.parse(row.date);
      final current = await DutyResolver().getResolvedDutiesForRange(
        date, date, onRosterVersions: (b, a) { base = b; allocated = a; });
      final original = current[row.date];
      final compared = _scanDuties[row.date];
      if (original == null || compared == null ||
          original.uniqueKey != compared.uniqueKey ||
          original.rawText != compared.rawText || original.remarks != compared.remarks) {
        _notice('Your duty has changed. Recheck the timesheet before updating.');
        return;
      }
      final service = ManualDutyService();
      final remarks = withConfirmedPayrollAttendance(original.remarks ?? '',
          row.type, plannedOn: row.plannedOn, plannedOff: row.plannedOff);
      if (row.type == 'RW' && original.dutyType == DutyType.restDay) {
        await service.saveManualChange(date: date, dutyType: DutyType.working,
          turnNumber: allocated[row.date]?.turnNumber ?? original.turnNumber ?? '',
          bookOn: row.workedOn, bookOff: row.workedOff,
          remarks: remarks, originalDuty: original);
      } else if (original.dutyType.countsAsWorking) {
        await service.saveEditedDuty(date: date,
          turnNumber: original.turnNumber ?? '', bookOn: row.workedOn,
          bookOff: row.workedOff, remarks: remarks, originalDuty: original);
      } else {
        _notice('The duty type needs manual review before updating.');
        return;
      }
      persisted = true;
      final verified = await DutyResolver().getResolvedDutiesForRange(
        date, date, onRosterVersions: (b, a) { base = b; allocated = a; });
      final saved = verified[row.date];
      PayStore.changes.value++;
      if (!mounted) return;
      if (saved == null || saved.bookOn != row.workedOn || saved.bookOff != row.workedOff) {
        _notice('Update saved but could not verify resolved times. Recheck the timesheet.');
        return;
      }
      final pay = measurePayTurn(saved, base[row.date], allocated[row.date]);
      final confirmedBooking = confirmedPayrollBooking(saved);
      final booked = allocated[row.date] ?? base[row.date];
      final matches = pay.restDay == (row.type == 'RW') &&
          (row.type == 'RW' || ((confirmedBooking?.on ?? booked?.bookOn) == row.plannedOn &&
            (confirmedBooking?.off ?? booked?.bookOff) == row.plannedOff && pay.overtime == _payrollOvertime(row, base[row.date])));
      setState(() {
        _scanDuties = {..._scanDuties, row.date: saved};
        _scanBase = Map<String, Duty>.of(_scanBase)..remove(row.date);
        _scanAllocated = Map<String, Duty>.of(_scanAllocated)..remove(row.date);
        if (base[row.date] != null) _scanBase[row.date] = base[row.date]!;
        if (allocated[row.date] != null) _scanAllocated[row.date] = allocated[row.date]!;
        _updatedRows.add(_rowId(row));
        if (matches) _discrepancies.remove(_rowId(row));
        _payrollStatuses[_rowId(row)] = matches
            ? 'Updated immediately — matches timesheet'
            : 'Worked times updated — booking or pay difference remains';
        _scanSummary = '${_discrepancies.length} discrepancies remaining.';
        _entries = _load();
      });
      if (matches && !_payrollRows.any((other) => other.date == row.date &&
          _group(other) != TimesheetReviewGroup.resolved) &&
          !_unreadAttendanceDates.contains(row.date)) {
        await _evidenceStore.removeVerified(_evidence, {row.date});
      }
      _notice(matches ? 'Roster Buddy updated.' : 'Worked times updated. Review remaining differences.');
    } catch (_) {
      _notice(persisted
          ? 'Correction saved, but the screen could not refresh. Recheck the timesheet.'
          : 'Could not save this correction. Recheck before retrying.');
    } finally {
      if (mounted) setState(() => _updatingDates.remove(row.date));
    }
  }

  TimesheetReviewGroup _group(TimesheetAttendanceRow row) =>
      timesheetReviewGroup(_payrollStatuses[_rowId(row)],
          discrepancy: _discrepancies.contains(_rowId(row)),
          rosterChecked: _rosterChecked);

  Widget _localReviewButton(_OvertimeEntry entry) => TextButton.icon(
      onPressed: _saving.contains(_key(entry.duty)) || _scanning
          ? null : () => _review(entry),
      icon: const Icon(Icons.rule),
      label: const Text('Review recorded overtime'));

  Widget _comparisonCard(TimesheetAttendanceRow row, List<_OvertimeEntry> local) {
    final id = _rowId(row);
    final mismatch = _discrepancies.contains(id);
    final status = _payrollStatuses[id] ?? 'Review required';
    final group = _group(row);
    final duty = _scanDuties[row.date];
    final base = _scanBase[row.date];
    final allocated = _scanAllocated[row.date];
    final pay = duty == null ? null : measurePayTurn(duty, base, allocated);
    final booked = allocated ?? base;
    final confirmed = confirmedPayrollBooking(duty);
    final isRdw = row.type == 'RW' || row.type == 'OW' ||
        ((row.type == 'O' || row.type == 'O?') && pay?.restDay == true);
    final hasOvertime = row.type != 'RW';
    final overtime = _payrollOvertime(row, base);
    final comparisons = <({String label, String value})>[];
    final notes = <String>[];
    void compare(String label, String payroll, String app) {
      if (comparisons.isNotEmpty) comparisons.add((label: label, value: ''));
      comparisons.add((label: 'Timesheet', value: payroll));
      comparisons.add((label: 'Roster Buddy', value: app));
    }

    if (pay != null && pay.restDay != isRdw) {
      notes.add('RDW classification differs');
      compare('Classification', isRdw ? 'Rest-day working' : 'Normal working',
          pay.restDay ? 'Rest-day working' : 'Normal working');
    }
    if (hasOvertime && (pay == null || pay.overtime != overtime)) {
      notes.add('Overtime differs');
      compare('Overtime', '$overtime min overtime',
          pay == null ? 'No entry' : '${pay.overtime} min overtime');
    }
    if (duty != null && (duty.bookOn != row.workedOn || duty.bookOff != row.workedOff)) {
      notes.add(duty.bookOn != row.workedOn && duty.bookOff == row.workedOff
          ? 'Book-on differs' : duty.bookOff != row.workedOff && duty.bookOn == row.workedOn
              ? 'Book-off differs' : 'Worked times differ');
      compare('Worked times', '${row.workedOn}–${row.workedOff}', _span(duty));
    }
    if (hasOvertime && duty != null &&
        !timesheetOvertimeBookingMatches(duty, base, allocated,
            rosteredOn: row.plannedOn, rosteredOff: row.plannedOff,
            workedOn: row.workedOn, workedOff: row.workedOff,
            expectedOvertime: overtime)) {
      notes.add('Booked times differ');
      compare('Booked times', '${row.plannedOn}–${row.plannedOff}',
          confirmed == null ? _span(booked) : '${confirmed.on}–${confirmed.off}');
    }
    if (comparisons.isEmpty && group != TimesheetReviewGroup.resolved) {
      compare('Attendance', isRdw ? 'Rest-day working' : '$overtime min overtime',
          !_rosterChecked ? 'Not checked' : duty == null ? 'No entry' :
          isRdw ? (pay!.restDay ? 'Rest-day working' : 'Normal working') : '${pay!.overtime} min overtime');
    }
    final summary = group == TimesheetReviewGroup.resolved
        ? (_updatedRows.contains(id) ? 'Updated successfully' :
            (row.type == 'OW' || (row.type == 'O?' && isRdw)) ? 'Rest-day working + $overtime min overtime matches' :
            isRdw ? 'Rest-day working matches' : '$overtime min overtime matches')
        : group == TimesheetReviewGroup.awaiting ? status
        : notes.isEmpty ? status : notes.join(' · ');
    return TimesheetReviewCard(
      key: ValueKey(id),
      date: DateTime.parse(row.date),
      status: summary,
      group: group,
      comparisons: group == TimesheetReviewGroup.resolved ? const [] : comparisons,
      updateLabel: _canUpdate(row) ? (row.type == 'O?'
          ? 'Original O code checked — update' : 'Update Roster Buddy') : null,
      updating: _updatingDates.contains(row.date),
      onUpdate: _scanning || _updatingDates.contains(row.date) || !_canUpdate(row)
          ? null : () => _updateRecordedDuty(row),
      details: [
        const Text('Timesheet', style: TextStyle(fontWeight: FontWeight.bold)),
        Text(_payrollText(row)),
        if (row.type == 'O?' && group == TimesheetReviewGroup.resolved)
          Text(isRdw ? 'RDW inferred from the roster. The scan did not read the attendance code.'
              : 'Overtime inferred from matching times. The scan did not read the attendance code.'),
        const SizedBox(height: 8),
        const Text('Roster Buddy', style: TextStyle(fontWeight: FontWeight.bold)),
        Text(_rosterText(row.date)),
        for (final entry in local) _localReviewButton(entry),
        if (mismatch)
          TextButton.icon(onPressed: _updatingDates.contains(row.date) || _scanning
              ? null : () => _emailManager(_emailDetails(row)),
            icon: const Icon(Icons.email_outlined), label: const Text('Email manager about this date')),
      ],
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.initialScanPages != null) {
        _checkSelectedPages();
      } else {
        _restoreSavedChecks();
      }
    });
  }

  Future<void> _restoreSavedChecks({bool reload = false}) async {
    if (_scanning || !mounted) return;
    final owner = widget.userId;
    setState(() {
      _scanning = true;
      _savedReviewError = null;
      if (reload) _entries = _load();
    });
    try {
      final evidence = await _evidenceStore.load();
      final entries = await _entries;
      if (!mounted || widget.userId != owner) return;
      if (evidence.isEmpty) {
        setState(() {
          _evidence = {};
          _payrollRows = [];
          _payrollStatuses = {};
          _discrepancies.clear();
          _unreadAttendanceDates = [];
          _matchedSpareDates = [];
          _matchedNormalDates = [];
          _unclearNormalDates = [];
          _checkedScan = false;
        });
        return;
      }
      await _compareEvidence(evidence, entries, announce: false);
    } catch (_) {
      if (mounted && widget.userId == owner) setState(() =>
        _savedReviewError = 'Could not load saved timesheet checks. Tap to retry.');
    } finally {
      if (mounted && widget.userId == owner) setState(() => _scanning = false);
    }
  }

  Future<void> _checkSelectedPages({bool reload = false}) async {
    final pages = _rescanned ?? widget.initialScanPages;
    if (pages == null || _scanning) return;
    setState(() {
      _scanning = true;
      _scanSummary = null;
      _checkedScan = false;
      _payrollRows = [];
      _payrollStatuses = {};
      _updatedRows.clear();
      _scanBase = {};
      _scanAllocated = {};
      _scanDuties = {};
      _discrepancies.clear();
      _rosterChecked = false;
      _unreadAttendanceDates = [];
      _matchedSpareDates = [];
      _matchedNormalDates = [];
      _unclearNormalDates = [];
      _readPlanned = {};
      if (reload) _entries = _load();
    });
    try {
      final entries = await _entries;
      if (!mounted) return;
      await _confirmPages(pages, entries.where(
        (entry) => !_confirmed.contains(_key(entry.duty))).toList());
    } catch (_) {
      if (mounted) setState(() => _scanSummary =
          'Could not check this timesheet. Retry using the selected scan.');
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  String _key(Duty duty) =>
      'pay.${widget.userId}.timesheet-confirmed.${payDateKey(duty.date)}';

  @override
  void didUpdateWidget(covariant OvertimeTimesheetSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshVersion != widget.refreshVersion ||
        oldWidget.userId != widget.userId) {
      if (oldWidget.userId != widget.userId) _rescanned = null;
      _confirmed.clear();
      _entries = _load();
      if (widget.initialScanPages == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _restoreSavedChecks();
        });
      }
    }
  }

  Future<List<_OvertimeEntry>> _load() async {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day - 55);
    final allocated = <String, Duty>{};
    final base = <String, Duty>{};
    final resolver = DutyResolver();
    final duties = Map<String, Duty>.of(await resolver.getResolvedDutiesForRange(
      start, now,
      onRosterVersions: (baseline, allocations) {
        base.addAll(baseline);
        allocated.addAll(allocations);
      },
    ));
    // Routine reviews keep the existing 55-day window. Explicit manager
    // follow-ups remain eligible until confirmed/denied, even when older.
    final prefix = 'pay.${widget.userId}.timesheet-confirmed.';
    for (final key in await _prefs.getKeys()) {
      if (!key.startsWith(prefix) || !key.endsWith('.review')) continue;
      final dateKey = key.substring(prefix.length, key.length - '.review'.length);
      final date = DateTime.tryParse(dateKey);
      if (date == null || !date.isBefore(start)) continue;
      final review = await _prefs.getStringList(key);
      if (review == null || review.length != 4 || review[1] != 'manager') continue;
      duties.addAll(await resolver.getResolvedDutiesForRange(date, date,
        onRosterVersions: (baseline, allocations) {
        base.addAll(baseline);
        allocated.addAll(allocations);
      }));
    }
    final entries = <_OvertimeEntry>[];
    for (final entry in duties.entries) {
      final duty = entry.value;
      final baseline = base[entry.key];
      final booking = allocated[entry.key] ?? (baseline?.isSpare == true ? baseline : null);
      if (duty.rawText != 'edited_times' || !dutyFinishedAt(duty, now) ||
          booking == null || !booking.dutyType.countsAsWorking) continue;
      final bookedMinutes = dutyMinutes(booking);
      final actualMinutes = dutyMinutes(duty);
      if (bookedMinutes == null || actualMinutes == null || actualMinutes <= bookedMinutes) continue;
      final pay = measurePayTurn(duty, baseline, allocated[entry.key]);
      // Preserve the separate RDW review workflow; normal Spare reviews use
      // the same total as Pay Calculator, not just the post-allocation extra.
      final minutes = baseline?.isSpare == true && !pay.restDay && !pay.sunday
          ? pay.overtime : actualMinutes - bookedMinutes;
      final signature = '${duty.bookOn}|${duty.bookOff}|${booking.bookOn}|${booking.bookOff}|$minutes';
      final key = _key(duty);
      final saved = await _prefs.getStringList('$key.review');
      if (saved == null &&
          await _prefs.getString(key) == '${duty.bookOn}|${duty.bookOff}|$minutes') {
        continue;
      }
      final review = saved != null && saved.length == 4 && saved[0] == signature ? saved : null;
      if (review != null && (review[1] == 'confirmed' || review[1] == 'denied')) continue;
      entries.add((
        duty: duty, booking: booking, source: switch (booking.source.name) {
          'fortyEightHour' => '48-hour', 'sevenDay' => '7-day', _ => '10-day',
        },
        minutes: minutes, signature: signature,
        amendedMinutes: int.tryParse(review?[3] ?? ''),
        deferredUntil: review?[1] == 'pending' || review?[1] == 'manager' ? DateTime.tryParse(review![2]) : null,
        managerFollowUp: review?[1] == 'manager',
      ));
    }
    return entries..sort((a, b) => b.duty.date.compareTo(a.duty.date));
  }

  void _notice(String message) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<bool> _save(_OvertimeEntry entry, String status, [String detail = '']) async {
    final key = _key(entry.duty);
    if (_saving.contains(key)) return false;
    setState(() => _saving.add(key));
    try {
      await _prefs.setStringList('$key.review', [
        entry.signature,
        status,
        status == 'pending' || status == 'manager' ? detail : '',
        status == 'amended' ? detail : entry.amendedMinutes?.toString() ?? '',
      ]);
      if (mounted) setState(() {
        if (status == 'confirmed' || status == 'denied') _confirmed.add(key);
        else _entries = _load();
      });
      return true;
    } catch (_) {
      _notice('Could not save the overtime review.');
      return false;
    } finally {
      if (mounted) setState(() => _saving.remove(key));
    }
  }

  Future<void> _review(_OvertimeEntry entry) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(child: ListView(shrinkWrap: true, children: [
        for (final (value, label) in [
          ('confirmed', 'Confirm on timesheet'), ('denied', 'Deny entry'),
          ('amended', 'Amend overtime minutes'), ('pending', 'Keep pending until next Tuesday'),
          ('manager', 'Email manager'),
        ])
          ListTile(title: Text(label), onTap: () => Navigator.pop(context, value)),
      ])),
    );
    if (!mounted || action == null) return;
    if (action == 'amended') {
      var value = (entry.amendedMinutes ?? entry.minutes).toString();
      final form = GlobalKey<FormState>();
      final amendment = await showDialog<String>(context: context, builder: (context) =>
        AlertDialog(
          title: const Text('Amend overtime under review'),
          // Payroll review and the roster record are independent.
          content: Form(key: form, child: TextFormField(
            initialValue: value, keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Overtime minutes'),
            onChanged: (text) => value = text,
            validator: (text) {
              final minutes = int.tryParse(text?.trim() ?? '');
              return minutes == null || minutes < 0 || minutes >= 1440
                  ? 'Enter between 0 and 1439 minutes.' : null;
            },
          )),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            FilledButton(onPressed: () {
              if (form.currentState!.validate()) Navigator.pop(context, value.trim());
            }, child: const Text('Save amendment')),
          ],
        ));
      if (mounted && amendment != null) await _save(entry, action, amendment);
    } else if (action == 'pending' || action == 'manager') {
      if (action == 'manager') {
        final opened = await _emailManager('${displayDate(entry.duty.date)}\n'
            'Timesheet: not confirmed against this recorded overtime.\n'
            'Roster Buddy: booked ${entry.booking.bookOn}–${entry.booking.bookOff}, '
            'recorded ${entry.duty.bookOn}–${entry.duty.bookOff}, '
            '${entry.amendedMinutes ?? entry.minutes} min overtime.');
        if (!opened) return;
      }
      if (mounted) {
        await _save(entry, action, followingTuesday(DateTime.now()).toIso8601String());
      }
    } else {
      await _save(entry, action);
    }
  }

  Future<void> _scan(List<_OvertimeEntry> pending) async {
    setState(() => _scanning = true);
    try {
      final picked = await FilePicker.pickFiles(type: FileType.custom,
        allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'], withData: true);
      if (!mounted || picked == null) return;
      final file = picked.files.single;
      final bytes = file.bytes;
      if (bytes == null) throw StateError('Missing file data');
      final pages = file.name.toLowerCase().endsWith('.pdf')
          ? await SmartScanEngine.recognisePdf(bytes: bytes, fileName: file.name)
          : [await SmartScanEngine.recogniseImage(bytes: bytes, fileName: file.name, timesheet: true)];
      if (!mounted) return;
      if (widget.initialScanPages != null) _rescanned = pages;
      _updatedRows.clear();
      await _confirmPages(pages, pending);
    } catch (_) {
      _notice('Could not read this timesheet. You can still review entries manually.');
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _confirmPages(List<SmartScanResult> pages,
      List<_OvertimeEntry> pending) async {
      _scanInfo = '${identical(pages, _rescanned) ? "Fresh rescan" : "Selected scan"} · '
          '${pages.any((p) => p.timesheetRows.trim().isNotEmpty) ? "Table reading available" : "No enlarged table reading"}';
      final positionedRostered = [
        for (final page in pages) ...timesheetColumnRosteredRows(page),
      ];
      final positionedAttendance = [
        for (final page in pages) ...timesheetColumnAttendanceRows(page),
      ];
      final rows = mergeTimesheetRows(<TimesheetAttendanceRow>{
        ...positionedAttendance,
        for (final page in pages) ...timesheetAttendanceRows(page.fullText),
        for (final page in pages)
          ...timesheetAttendanceRows(SmartScanPageTextReconstructor.reconstruct(page)),
        for (final page in pages)
          ...timesheetAttendanceRows(timesheetGeometryText(page)),
        for (final page in pages) ...timesheetAttendanceRows(page.alternateText),
        for (final page in pages)
          for (final reading in page.additionalReadings)
            ...timesheetAttendanceRows(reading),
      }.where((row) {
        // A flattened missing-code pair can be the middle rostered columns.
        // Only discard that inference if geometry places those exact times
        // in the middle, with no attendance cells or positional attendance.
        if (row.type != 'O?' || positionedAttendance.any((r) => r.date == row.date)) return true;
        return !positionedRostered.any((r) => r.date == row.date &&
            r.attendanceEmpty && r.on == row.workedOn && r.off == row.workedOff);
      }));
      final plannedReadings = <String, Set<({String on, String off})>>{};
      for (final item in positionedRostered) {
        plannedReadings.putIfAbsent(item.date, () => {}).add((on: item.on, off: item.off));
      }
      final positionedDates = plannedReadings.keys.toSet();
      for (final page in pages) {
        for (final reading in [page.fullText, timesheetGeometryText(page),
          SmartScanPageTextReconstructor.reconstruct(page), page.alternateText,
          ...page.additionalReadings]) {
          for (final item in timesheetPlannedRows(reading)) {
            if (positionedDates.contains(item.date)) continue;
            plannedReadings.putIfAbsent(item.date, () => {}).add((on: item.on, off: item.off));
          }
        }
      }
      final codes = timesheetDayCodes([
        for (final page in pages) ...[page.fullText, timesheetGeometryText(page),
          SmartScanPageTextReconstructor.reconstruct(page), page.alternateText,
          ...page.additionalReadings],
      ]);
      _recovered = recoverTimesheetFields(pages.map((p) => p.timesheetRows),
          codes, plannedReadings);
      recoverOrdinaryClocks([
        for (final page in pages) ...[page.fullText, page.alternateText,
          timesheetGeometryText(page), page.timesheetRows, ...page.additionalReadings],
      ], codes.keys.where((d) => codes[d]!.isEmpty &&
          !rows.any((r) => r.date == d)).toSet(), plannedReadings);
      final readDates = <String>{
        ...codes.keys,
        for (final row in rows) row.date,
        ...plannedReadings.keys,
        for (final page in pages) ...timesheetReadDates(page.fullText),
        for (final page in pages) ...timesheetReadDates(timesheetGeometryText(page)),
        for (final page in pages)
          ...timesheetReadDates(SmartScanPageTextReconstructor.reconstruct(page)),
      };
      final incoming = <String, TimesheetDayEvidence>{
        for (final date in readDates) date: TimesheetDayEvidence(
          rows.where((row) => row.date == date).toList(),
          plannedReadings[date] ?? <PlannedTimes>{}, codes[date] ?? <String>{}),
      };
      try {
        await _evidenceStore.merge(incoming);
      } catch (_) {
        if (mounted) setState(() => _savedReviewError =
          'Could not save this timesheet check. Keep the original and reupload it.');
      }
      if (!mounted) return;
      await _compareEvidence(incoming, pending);
  }

  // A complete Monday–Saturday leave pattern is independent of base turns.
  bool _hasCompleteLeaveWeek(String date,
      Map<String, TimesheetDayEvidence> evidence, Map<String, Duty> duties) {
    final day = DateTime.parse(date);
    if (day.weekday == DateTime.sunday) return false;
    final monday = day.subtract(Duration(days: day.weekday - 1));
    var al = 0;
    var nd = 0;
    for (var i = 0; i < 6; i++) {
      final key = payDateKey(monday.add(Duration(days: i)));
      final duty = duties[key];
      final scan = evidence[key];
      if (duty == null || duty.dutyType != DutyType.annualLeave ||
          (duty.remarks ?? '').toLowerCase().contains('floating') ||
          scan == null || scan.rows.isNotEmpty || scan.codes.length != 1) {
        return false;
      }
      if (scan.codes.single == 'AL') {
        al++;
      } else if (scan.codes.single == 'ND' && scan.planned.every(
          (t) => t.on == '00:00' && t.off == '00:00')) {
        nd++;
      } else {
        return false;
      }
    }
    return al == 4 && nd == 2;
  }

  Future<void> _compareEvidence(Map<String, TimesheetDayEvidence> evidence,
      List<_OvertimeEntry> pending, {bool announce = true}) async {
      final rows = mergeTimesheetRows(evidence.values.expand((day) => day.rows));
      final plannedReadings = {for (final entry in evidence.entries)
        entry.key: entry.value.planned};
      final overtime = rows.where((row) => row.type == 'O' || row.type == 'O?' || row.type == 'OW').toList();
      final restDays = rows.where((row) => row.type == 'RW' || row.type == 'OW').toList();
      final statuses = <String, String>{};
      var matched = 0;
      final dates = evidence.keys.toList()..sort();
      final unreadAttendanceDates = <String>[];
      final matchedSpareDates = <String>[];
      final matchedNormalDates = <String>[];
      final unclearNormalDates = <String>[];
      Map<String, Duty> base = {};
      Map<String, Duty> allocated = {};
      Map<String, Duty> duties = {};
      final discrepancies = <String>{};
      var rosterChecked = false;
      if (dates.isNotEmpty) {
        try {
          duties = await DutyResolver().getResolvedDutiesForRange(
            DateTime.parse(dates.first), DateTime.parse(dates.last),
            onRosterVersions: (baseline, allocations) {
              base = baseline;
              allocated = allocations;
            },
          );
          rosterChecked = true;
          for (final date in dates) {
            final duty = duties[date];
            if (rows.any((row) => row.date == date)) continue;
            if (duty == null) {
              unclearNormalDates.add(date);
              continue;
            }
            final codes = evidence[date]!.codes;
            if (codes.isNotEmpty) {
              final times = plannedReadings[date]!;
              // Explicit absence codes take precedence over planned hours.
              // ND may have blank planned fields; nonzero readings remain
              // ambiguous. Actual attendance rows are handled separately.
              final compatible = codes.length == 1 &&
                  timesheetAbsenceMatches(codes.single, duty.dutyType,
                    remarks: duty.dutyType == DutyType.annualLeave &&
                        codes.single == 'ND' &&
                        _hasCompleteLeaveWeek(date, evidence, duties)
                        ? 'block annual leave' : duty.remarks,
                    zeroTimes: times.isEmpty || times.every((t) =>
                        t.on == '00:00' && t.off == '00:00'));
              (compatible ? matchedNormalDates : unclearNormalDates).add(date);
              continue;
            }
            if (!duty.dutyType.countsAsWorking || !dutyFinishedAt(duty, DateTime.now())) {
              unclearNormalDates.add(date);
              continue;
            }
            final pay = measurePayTurn(duty, base[date], allocated[date]);
            final readings = plannedReadings[date];
            if (readings != null && readings.length == 1 &&
                matchesExtendedSpareTimes(duty, base[date], allocated[date],
                    payrollOn: readings.single.on, payrollOff: readings.single.off)) {
              matchedSpareDates.add(date);
              continue;
            }
            if (pay.restDay || pay.overtime > 0) {
              unreadAttendanceDates.add(date);
            } else if (readings != null && readings.length == 1 &&
                ((duty.dutyType.countsAsWorking && duty.hasTimes &&
                readings.single.on == duty.bookOn && readings.single.off == duty.bookOff) ||
                (duty.dutyType == DutyType.restDay &&
                readings.single.on == '00:00' && readings.single.off == '00:00'))) {
              matchedNormalDates.add(date);
            } else {
              unclearNormalDates.add(date);
            }
          }
          unreadAttendanceDates.sort((a, b) => b.compareTo(a));
          matchedSpareDates.sort((a, b) => b.compareTo(a));
          matchedNormalDates.sort((a, b) => b.compareTo(a));
          unclearNormalDates.sort((a, b) => b.compareTo(a));
          for (final row in rows) {
            final id = _rowId(row);
            if (evidence[row.date]!.codes.isNotEmpty ||
                rows.where((other) => other.date == row.date).length > 1) {
              statuses[id] = 'Conflicting scan readings — check original';
              continue;
            }
            final duty = duties[row.date];
            if (row.type == 'O?') {
              final confirmedBooking = confirmedPayrollBooking(duty);
              if (matchesUncodedOvertime(duty, base[row.date], allocated[row.date],
                  rosteredOn: row.plannedOn, rosteredOff: row.plannedOff,
                  workedOn: row.workedOn, workedOff: row.workedOff,
                  expectedOvertime: _payrollOvertime(row, base[row.date]))) {
                statuses[id] = 'Matches Roster Buddy';
              } else if (confirmedBooking?.on == row.plannedOn &&
                  confirmedBooking?.off == row.plannedOff &&
                  duty?.bookOn == row.workedOn && duty?.bookOff == row.workedOff) {
                statuses[id] = 'Previously checked against original — matches confirmed payroll';
              } else {
                statuses[id] = 'Overtime code unclear — check original';
              }
              continue;
            }
            final review = timesheetAttendanceReview(
                duty, base[row.date], allocated[row.date],
                code: row.type,
                rosteredOn: row.plannedOn, rosteredOff: row.plannedOff,
                workedOn: row.workedOn, workedOff: row.workedOff,
                expectedOvertime: _payrollOvertime(row, base[row.date]));
            if (review.differences.isNotEmpty) {
              discrepancies.add(id);
              statuses[id] = review.differences.join(' · ');
            } else {
              statuses[id] = review.awaiting ?? 'Matches Roster Buddy';
            }
          }
        } catch (_) {
          rosterChecked = false;
          discrepancies.clear();
          unreadAttendanceDates.clear();
          matchedSpareDates.clear();
          matchedNormalDates.clear();
          unclearNormalDates.clear();
        }
      }
      if (!rosterChecked) {
        unclearNormalDates.addAll(dates.where((d) => !rows.any((r) => r.date == d)));
      }
      if (rosterChecked) {
        for (final entry in pending) {
          if (!mounted) return;
          final date = payDateKey(entry.duty.date);
          final candidates = rows.where((row) => row.date == date).toList();
          final spare = base[date]?.isSpare == true;
          final matchedRow = candidates.length == 1 &&
              (candidates.single.type == 'O' || candidates.single.type == 'OW' ||
                  candidates.single.type == 'O?') &&
              statuses[_rowId(candidates.single)] == 'Matches Roster Buddy' &&
              _payrollOvertime(candidates.single, base[date]) == entry.minutes;
          final matchedSpare = spare && matchedSpareDates.contains(date) &&
              duties[date] != null &&
              measurePayTurn(duties[date]!, base[date], allocated[date]).overtime == entry.minutes;
          if ((entry.amendedMinutes == null || entry.amendedMinutes == entry.minutes) &&
              (matchedRow || matchedSpare) && await _save(entry, 'confirmed')) {
            matched++;
            if (matchedRow) statuses[_rowId(candidates.single)] = 'Confirmed against recorded overtime';
          }
        }
      }
      final summary = rows.isEmpty && matchedSpareDates.isEmpty && matchedNormalDates.isEmpty
          ? 'No overtime or rest-day working rows could be read. Check the original or upload a clearer scan; this does not mean there is no overtime.'
          : '${overtime.length} overtime and ${restDays.length} rest-day working rows found. '
            '${discrepancies.length} discrepancies. $matched overtime confirmed automatically.'
            '${matchedSpareDates.isEmpty ? '' : ' ${matchedSpareDates.length} extended Spare shifts match.'}'
            '${matchedNormalDates.isEmpty ? '' : ' ${matchedNormalDates.length} normal rostered dates match.'}'
            '${unclearNormalDates.isEmpty ? '' : ' ${unclearNormalDates.length} other dates need checking.'}'
            '${unreadAttendanceDates.isEmpty ? '' : ' ${unreadAttendanceDates.length} dates need original-sheet verification.'}'
            '${rosterChecked ? '' : ' Roster lookup unavailable.'}';
      if (mounted) setState(() {
        _manualChecks.clear();
        _uploaded = announce;
        _evidence = evidence;
        if (!rosterChecked && evidence.isNotEmpty) {
          _savedReviewError ??= 'Roster comparison unavailable. Saved timesheet checks have been retained. Tap to retry.';
        }
        _scanSummary = summary;
        _checkedScan = true;
        _payrollRows = rows;
        _payrollStatuses = statuses;
        // DutyResolver returns immutable snapshots; the review screen owns mutable copies.
        _scanBase = Map<String, Duty>.of(base);
        _scanAllocated = Map<String, Duty>.of(allocated);
        _scanDuties = Map<String, Duty>.of(duties);
        _rosterChecked = rosterChecked;
        _unreadAttendanceDates = unreadAttendanceDates;
        _matchedSpareDates = matchedSpareDates;
        _matchedNormalDates = matchedNormalDates;
        _unclearNormalDates = unclearNormalDates;
        _readPlanned = {for (final item in plannedReadings.entries)
          if (item.value.length == 1) item.key: item.value.single};
        _discrepancies..clear()..addAll(discrepancies);
      });
      if (rosterChecked) {
        final outstanding = <String>{
          ...unreadAttendanceDates,
          ...unclearNormalDates,
          for (final row in rows)
            if (timesheetReviewGroup(statuses[_rowId(row)],
                discrepancy: discrepancies.contains(_rowId(row)),
                rosterChecked: true) != TimesheetReviewGroup.resolved) row.date,
        };
        try {
          await _evidenceStore.removeVerified(evidence,
              evidence.keys.where((date) => !outstanding.contains(date)).toSet());
        } catch (_) {
          if (mounted) setState(() => _savedReviewError =
              'Could not update saved timesheet checks. Tap to retry.');
        }
      }
      if (announce) _notice(summary);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<_OvertimeEntry>>(
    future: _entries,
    builder: (context, snapshot) {
      final pending = (snapshot.data ?? [])
          .where((entry) => !_confirmed.contains(_key(entry.duty)))
          .toList();
      List<_OvertimeEntry> localFor(String date) =>
          pending.where((entry) => payDateKey(entry.duty.date) == date).toList();
      // Ordinary-time snapshots are not payroll confirmations. Never hide an
      // existing outstanding overtime or manager follow-up because of them.
      final covered = <String>{..._payrollRows.map((row) => row.date), ..._unreadAttendanceDates, ..._matchedSpareDates};
      final unmatchedLocal = pending.where((entry) => !covered.contains(payDateKey(entry.duty.date)) &&
          (!widget.actionsOnly || entry.managerFollowUp)).toList();
      final needsAction = _payrollRows.where((row) => _group(row) == TimesheetReviewGroup.action).toList();
      final awaiting = _payrollRows.where((row) => _group(row) == TimesheetReviewGroup.awaiting).toList();
      final resolved = _payrollRows.where((row) => _group(row) == TimesheetReviewGroup.resolved).toList();
      final calendar = _uploaded && _checkedScan && !widget.actionsOnly
          ? timesheetCalendar(_evidence.keys) : <String>[];
      final resolvedDates = {...resolved.map((r) => r.date), ..._matchedNormalDates, ..._matchedSpareDates};
      final actionDates = needsAction.map((r) => r.date).toSet();
      Widget dayCard(String date) {
        final local = localFor(date);
        final rows = _payrollRows.where((r) => r.date == date).toList();
        if (rows.length == 1) return _comparisonCard(rows.single, local);
        if (_matchedSpareDates.contains(date)) return _matchedSpareCard(date);
        if (_unreadAttendanceDates.contains(date)) return _unreadAttendanceCard(date, local);
        if (rows.isEmpty && _evidence.containsKey(date)) {
          return _normalDayCard(date, matched: _matchedNormalDates.contains(date));
        }
        return TimesheetReviewCard(
          key: ValueKey('gap-$date'), date: DateTime.parse(date),
          status: rows.isEmpty ? 'Date unread · check original' : 'Conflicting scan readings',
          group: TimesheetReviewGroup.awaiting, comparisons: const [],
          details: [
            if (rows.isEmpty) const Text('No row was read for this date. Check the sheet or upload a clearer copy.'),
            for (final row in rows) Text(_payrollText(row)),
            Text(_rosterText(date)),
            for (final entry in local) _localReviewButton(entry),
          ]);
      }
      if (!showTimesheetReview(actionsOnly: widget.actionsOnly,
          discrepancies: needsAction.length, awaiting: awaiting.length + _unreadAttendanceDates.length,
          pendingLocal: unmatchedLocal.length,
          hasError: _savedReviewError != null || snapshot.hasError)) {
        return const SizedBox.shrink();
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.schedule, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Timesheet review',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurface,
                    fontSize: 17,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          const Text('Review differences. Tap a date for full details.'),
          if (_savedReviewError != null) ListTile(
            title: Text(_savedReviewError!),
            onTap: widget.initialScanPages != null ? () => _checkSelectedPages(reload: true) : () => _restoreSavedChecks(reload: true),
          ),
          if (widget.initialScanPages != null) ...[
            if (_scanning) const Text('Checking selected timesheet…'),
            if (_scanSummary != null && calendar.isEmpty) Text(_scanSummary!),
            OutlinedButton.icon(
              onPressed: _scanning || _updatingDates.isNotEmpty ? null : () => _checkSelectedPages(reload: true),
              icon: const Icon(Icons.refresh),
              label: const Text('Compare saved scan with roster'),
            ),
            if (SmartScanEngine.isSupported)
              OutlinedButton.icon(
                onPressed: _scanning || !snapshot.hasData || _updatingDates.isNotEmpty
                    ? null : () => _scan(pending),
                icon: const Icon(Icons.document_scanner_outlined),
                label: const Text('Rescan original image or PDF'),
              ),
            if (_checkedScan && _scanInfo != null) Text(_scanInfo!),
            if (_checkedScan && _recovered.isNotEmpty)
              Text('Enlarged scan recovered details for ${(_recovered.toList()..sort()).map((d) => displayDate(DateTime.parse(d))).join(", ")}.'),
          ] else if (!widget.actionsOnly && (pending.isNotEmpty || widget.showUploadWhenEmpty) &&
              SmartScanEngine.isSupported)
            OutlinedButton.icon(
              onPressed: _scanning || !snapshot.hasData ||
                  snapshot.connectionState == ConnectionState.waiting
                  ? null : () => _scan(pending),
              icon: const Icon(Icons.upload_file),
              label: Text(_scanning ? 'Reading timesheet…' : 'Upload timesheet'),
            ),
          if (snapshot.connectionState == ConnectionState.waiting)
            const LinearProgressIndicator()
          else if (snapshot.hasError)
            const ListTile(title: Text('Could not load overtime. Pull down to retry.'))
          else if (!widget.actionsOnly && pending.isEmpty && !_checkedScan)
            const ListTile(title: Text('No locally recorded overtime awaiting confirmation.')),
          if (_checkedScan || pending.isNotEmpty) ...[
            const SizedBox(height: 8),
            if (calendar.isNotEmpty) ...[
              Text('${calendar.length} dates · ${resolvedDates.length} matched · '
                  '${actionDates.length} discrepancies · '
                  '${calendar.length - resolvedDates.length - actionDates.length} to check',
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 10),
              for (final date in calendar) dayCard(date),
            ] else ...[
            if (!widget.actionsOnly || needsAction.isNotEmpty) TimesheetReviewSection(
              key: const ValueKey('action'),
              group: TimesheetReviewGroup.action,
              title: 'Discrepancies to action',
              count: needsAction.length,
              initiallyExpanded: true,
              emptyMessage: _rosterChecked ? 'No confirmed discrepancies to action.' : 'No confirmed comparison available.',
              children: [for (final row in needsAction) _comparisonCard(row, localFor(row.date))],
            ),
            if (!widget.actionsOnly || awaiting.isNotEmpty || _unreadAttendanceDates.isNotEmpty || unmatchedLocal.isNotEmpty) TimesheetReviewSection(
              key: const ValueKey('awaiting'),
              group: TimesheetReviewGroup.awaiting,
              title: 'Awaiting payroll confirmation',
              count: awaiting.length + _unreadAttendanceDates.length +
                   (widget.actionsOnly ? 0 : _unclearNormalDates.length) + unmatchedLocal.length,
              initiallyExpanded: true,
              emptyMessage: 'Nothing awaiting confirmation.',
              children: [
                for (final row in awaiting) _comparisonCard(row, localFor(row.date)),
                for (final date in _unreadAttendanceDates) _unreadAttendanceCard(date, localFor(date)),
                if (!widget.actionsOnly)
                  for (final date in _unclearNormalDates) _normalDayCard(date, matched: false),
                for (final entry in unmatchedLocal)
                  TimesheetReviewCard(
                    key: ValueKey('local-${payDateKey(entry.duty.date)}'),
                    date: entry.duty.date,
                    status: entry.managerFollowUp ? 'Manager follow-up required · ${entry.amendedMinutes ?? entry.minutes} min overtime' : '${entry.amendedMinutes ?? entry.minutes} min overtime awaiting confirmation',
                    group: TimesheetReviewGroup.awaiting,
                    comparisons: [(label: 'Roster Buddy', value: '${entry.booking.bookOff} → ${entry.duty.bookOff}')],
                    details: [
                      Text('${entry.source} sheet · check Tuesday ${displayDate(entry.deferredUntil ?? followingTuesday(entry.duty.date))}'),
                      _localReviewButton(entry),
                    ],
                  ),
              ],
            ),
            if (!widget.actionsOnly) TimesheetReviewSection(
              key: const ValueKey('resolved'),
              group: TimesheetReviewGroup.resolved,
              title: 'Confirmed and resolved',
              count: resolved.length + _matchedSpareDates.length + _matchedNormalDates.length,
              initiallyExpanded: true,
              emptyMessage: 'No confirmed entries yet.',
              children: [
                for (final row in resolved) _comparisonCard(row, localFor(row.date)),
                for (final date in _matchedSpareDates) _matchedSpareCard(date),
                for (final date in _matchedNormalDates) _normalDayCard(date, matched: true),
              ],
            ),
            ],
            if (_discrepancies.isNotEmpty) ...[
              const SizedBox(height: 8),
              SizedBox(width: double.infinity, child: FilledButton.icon(
                onPressed: _updatingDates.isNotEmpty || _scanning ? null : () => _emailManager(_payrollRows
                    .where((row) => _discrepancies.contains(_rowId(row)))
                    .map(_emailDetails).join('\n\n')),
                icon: const Icon(Icons.email_outlined),
                label: Text('Email remaining discrepancies (${_discrepancies.length})'),
              )),
            ],
          ],
          const SizedBox(height: 16),
        ],
      );
    },
  );
}
