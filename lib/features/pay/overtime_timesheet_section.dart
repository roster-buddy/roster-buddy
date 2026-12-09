import 'package:file_picker/file_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/formatters/roster_date_format.dart';
import '../../core/models/duty.dart';
import '../../core/models/duty_type.dart';
import '../../core/services/duty_resolver.dart';
import '../../core/services/driver_email_identity.dart';
import 'roster_pay.dart';
import 'timesheet_overtime_rows.dart';
import '../smart_scan/smart_scan_local_engine.dart';
import '../smart_scan/smart_scan_page_text_reconstructor.dart';
import '../smart_scan/smart_scan_result.dart';

class OvertimeTimesheetSection extends StatefulWidget {
  const OvertimeTimesheetSection({
    required this.userId,
    required this.refreshVersion,
    this.showUploadWhenEmpty = false,
    this.initialScanPages,
    super.key,
  });

  final String userId;
  final int refreshVersion;
  final bool showUploadWhenEmpty;
  final List<SmartScanResult>? initialScanPages;

  @override
  State<OvertimeTimesheetSection> createState() => _OvertimeTimesheetSectionState();
}

typedef _OvertimeEntry = ({
  Duty duty, Duty booking, String source, int minutes, String signature,
  int? amendedMinutes, DateTime? deferredUntil,
});

class _OvertimeTimesheetSectionState extends State<OvertimeTimesheetSection> {
  final _prefs = SharedPreferencesAsync();
  final _saving = <String>{};
  final _confirmed = <String>{};
  late Future<List<_OvertimeEntry>> _entries = _load();
  bool _scanning = false;
  String? _scanSummary;
  bool _checkedScan = false;
  List<TimesheetAttendanceRow> _payrollRows = [];
  Map<String, String> _payrollStatuses = {};
  Map<String, Duty> _scanBase = {};
  Map<String, Duty> _scanAllocated = {};
  Map<String, Duty> _scanDuties = {};
  final _discrepancies = <String>{};
  bool _rosterChecked = false;

  String _rowId(TimesheetAttendanceRow row) =>
      '${row.date}|${row.type}|${row.plannedOn}|${row.plannedOff}|${row.workedOn}|${row.workedOff}';

  String _span(Duty? duty) {
    if (duty == null) return 'No entry';
    if (!duty.dutyType.countsAsWorking) return duty.dutyType == DutyType.restDay
        ? 'Rest day' : duty.dutyType.name;
    return duty.hasTimes ? '${duty.bookOn}–${duty.bookOff}' : 'Working — times unavailable';
  }

  String _payrollText(TimesheetAttendanceRow row) =>
      'Planned: ${row.type == 'RW' ? 'Rest day (00:00–00:00)' : '${row.plannedOn}–${row.plannedOff}'}\n'
      'Worked: ${row.workedOn}–${row.workedOff}\n'
      '${row.type == 'RW' ? 'Rest-day working: Yes' : 'Overtime: ${timesheetExtraMinutes(row)} min'}';

  String _rosterText(String date) {
    if (!_rosterChecked) return 'Roster lookup unavailable';
    final duty = _scanDuties[date];
    final base = _scanBase[date];
    final allocated = _scanAllocated[date];
    if (duty == null) return 'No Roster Buddy entry for this date';
    final pay = measurePayTurn(duty, base, allocated);
    return 'Base: ${_span(base)}\n'
        'Booked: ${_span(allocated ?? base)}\n'
        'Recorded: ${_span(duty)}\n'
        'Overtime: ${pay.overtime} min · RDW: ${pay.restDay ? 'Yes' : 'No'}'
        '${duty.rawText == 'edited_times' ? '' : '\nRecorded times may be rostered rather than manually confirmed.'}';
  }

  Future<void> _emailJay(String details) async {
    final key = 'pay.${widget.userId}.timesheet-jay-email';
    var address = await _prefs.getString(key) ?? '';
    if (!mounted) return;
    if (address.isEmpty) {
      final form = GlobalKey<FormState>();
      final result = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Jay’s email address'),
          content: Form(key: form, child: TextFormField(
            initialValue: address,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'Email address'),
            onChanged: (value) => address = value,
            validator: (value) => RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+

  @override
  void initState() {
    super.initState();
    if (widget.initialScanPages != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _checkSelectedPages();
      });
    }
  }

  Future<void> _checkSelectedPages({bool reload = false}) async {
    final pages = widget.initialScanPages;
    if (pages == null || _scanning) return;
    setState(() {
      _scanning = true;
      _scanSummary = null;
      _checkedScan = false;
      _payrollRows = [];
      _payrollStatuses = {};
      _scanBase = {};
      _scanAllocated = {};
      _scanDuties = {};
      _discrepancies.clear();
      _rosterChecked = false;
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
      _confirmed.clear();
      _entries = _load();
    }
  }

  Future<List<_OvertimeEntry>> _load() async {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day - 55);
    Map<String, Duty> allocated = {};
    final duties = await DutyResolver().getResolvedDutiesForRange(
      start, now,
      onRosterVersions: (_, allocations) => allocated = allocations,
    );
    final entries = <_OvertimeEntry>[];
    for (final entry in duties.entries) {
      final duty = entry.value;
      final booking = allocated[entry.key];
      if (duty.rawText != 'edited_times' || !dutyFinishedAt(duty, now) ||
          booking == null || !booking.dutyType.countsAsWorking) continue;
      final bookedMinutes = dutyMinutes(booking);
      final actualMinutes = dutyMinutes(duty);
      if (bookedMinutes == null || actualMinutes == null || actualMinutes <= bookedMinutes) continue;
      final minutes = actualMinutes - bookedMinutes;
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
        deferredUntil: review?[1] == 'pending' ? DateTime.tryParse(review![2]) : null,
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
        status == 'pending' ? detail : '',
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
          ('manager', 'Email Jay'),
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
        await _emailJay('${displayDate(entry.duty.date)}\n'
            'Timesheet: not confirmed against this recorded overtime.\n'
            'Roster Buddy: booked ${entry.booking.bookOn}–${entry.booking.bookOff}, '
            'recorded ${entry.duty.bookOn}–${entry.duty.bookOff}, '
            '${entry.amendedMinutes ?? entry.minutes} min overtime.');
      }
      if (mounted) {
        await _save(entry, 'pending', followingTuesday(DateTime.now()).toIso8601String());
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
          : [await SmartScanEngine.recogniseImage(bytes: bytes, fileName: file.name)];
      if (!mounted) return;
      await _confirmPages(pages, pending);
    } catch (_) {
      _notice('Could not read this timesheet. You can still review entries manually.');
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _confirmPages(List<SmartScanResult> pages,
      List<_OvertimeEntry> pending) async {
      final rows = mergeTimesheetRows(<TimesheetAttendanceRow>{
        for (final page in pages) ...timesheetAttendanceRows(page.fullText),
        for (final page in pages)
          ...timesheetAttendanceRows(SmartScanPageTextReconstructor.reconstruct(page)),
        for (final page in pages)
          ...timesheetAttendanceRows(timesheetGeometryText(page)),
        for (final page in pages) ...timesheetAttendanceRows(page.alternateText),
        for (final page in pages)
          for (final reading in page.additionalReadings)
            ...timesheetAttendanceRows(reading),
      });
      final overtime = rows.where((row) => row.type != 'RW').toList();
      final restDays = rows.where((row) => row.type == 'RW').toList();
      final statuses = <String, String>{};
      var matched = 0;
      for (final entry in pending) {
        if (!mounted) return;
        final date = payDateKey(entry.duty.date);
        final candidates = rows.where((row) => row.date == date).toList();
        if ((entry.amendedMinutes == null || entry.amendedMinutes == entry.minutes) &&
            candidates.length == 1 && candidates.single.type == 'O' && candidates.single.plannedOn == entry.booking.bookOn &&
            candidates.single.plannedOff == entry.booking.bookOff &&
            candidates.single.workedOn == entry.duty.bookOn &&
            candidates.single.workedOff == entry.duty.bookOff &&
            await _save(entry, 'confirmed')) {
          matched++;
          statuses[_rowId(candidates.single)] = 'Confirmed against recorded overtime';
        }
      }
      final dates = rows.map((row) => row.date).toList()..sort();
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
          for (final row in rows) {
            final id = _rowId(row);
            if (rows.where((other) => other.date == row.date).length > 1) {
              statuses[id] = 'Conflicting scan readings — check original';
              continue;
            }
            if (row.type == 'O?') {
              statuses[id] = 'Overtime code unclear — check original';
              continue;
            }
            final booking = allocated[row.date] ?? base[row.date];
            final duty = duties[row.date];
            final pay = duty == null ? null : measurePayTurn(duty, base[row.date], allocated[row.date]);
            final differences = <String>[];
            if (duty == null) {
              differences.add('No Roster Buddy entry');
            } else {
              if (pay!.restDay != (row.type == 'RW')) differences.add('Rest-day working classification differs');
              if (duty.bookOn != row.workedOn || duty.bookOff != row.workedOff) {
                differences.add('Worked times differ');
              }
              if (row.type == 'O') {
                if (booking?.bookOn != row.plannedOn || booking?.bookOff != row.plannedOff) {
                  differences.add('Booked times differ');
                }
                if (pay.overtime != timesheetExtraMinutes(row)) {
                  differences.add('Overtime differs by ${(pay.overtime - timesheetExtraMinutes(row)).abs()} min');
                }
              }
            }
            if (differences.isNotEmpty) {
              discrepancies.add(id);
              statuses[id] = differences.join(' · ');
            } else {
              statuses[id] = 'Matches Roster Buddy';
            }
          }
        } catch (_) {
          rosterChecked = false;
          discrepancies.clear();
        }
      }
      final summary = rows.isEmpty
          ? 'No overtime or rest-day working rows could be read. Check the original or upload a clearer scan; this does not mean there is no overtime.'
          : '${overtime.length} overtime and ${restDays.length} rest-day working rows found. '
            '${discrepancies.length} discrepancies. $matched overtime confirmed automatically.'
            '${rosterChecked ? '' : ' Roster lookup unavailable.'}';
      if (mounted) setState(() {
        _scanSummary = summary;
        _checkedScan = true;
        _payrollRows = rows;
        _payrollStatuses = statuses;
        _scanBase = base;
        _scanAllocated = allocated;
        _scanDuties = duties;
        _rosterChecked = rosterChecked;
        _discrepancies..clear()..addAll(discrepancies);
      });
      _notice(summary);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<_OvertimeEntry>>(
    future: _entries,
    builder: (context, snapshot) {
      final pending = (snapshot.data ?? [])
          .where((entry) => !_confirmed.contains(_key(entry.duty)))
          .toList();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.schedule, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Overtime to confirm',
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
          const Text('Check recorded overtime against Tuesday’s timesheet.'),
          if (widget.initialScanPages != null) ...[
            if (_scanning) const Text('Checking selected timesheet…'),
            if (_scanSummary != null) Text(_scanSummary!),
            OutlinedButton.icon(
              onPressed: _scanning ? null : () => _checkSelectedPages(reload: true),
              icon: const Icon(Icons.refresh),
              label: const Text('Check selected timesheet again'),
            ),
          ] else if ((pending.isNotEmpty || widget.showUploadWhenEmpty) &&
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
          else if (pending.isEmpty && !_checkedScan)
            const ListTile(title: Text('No locally recorded overtime awaiting confirmation.'))
          else
            for (final entry in pending)
              Card(
                child: ListTile(
                  onTap: _saving.contains(_key(entry.duty)) || _scanning ? null : () => _review(entry),
                  title: Text('${displayDate(entry.duty.date)} · ${entry.amendedMinutes ?? entry.minutes} min overtime'),
                  subtitle: Text('${entry.source} book-off ${entry.booking.bookOff} · Recorded ${entry.duty.bookOff}\n'
                      'Check Tuesday ${displayDate(entry.deferredUntil ?? followingTuesday(entry.duty.date))}'),
                  trailing: const Icon(Icons.chevron_right),
                ),
              ),
          if (_payrollRows.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text('Payroll timesheet entries',
                style: Theme.of(context).textTheme.titleMedium),
            const Text('Compare the payroll timesheet with your recorded duties. Check differences before emailing Jay.'),
            if (_discrepancies.isNotEmpty)
              OutlinedButton.icon(
                onPressed: () => _emailJay(_payrollRows
                    .where((row) => _discrepancies.contains(_rowId(row)))
                    .map(_emailDetails).join('\n\n')),
                icon: const Icon(Icons.email_outlined),
                label: const Text('Email Jay all discrepancies'),
              ),
            for (final row in _payrollRows) _comparisonCard(row),
          ],
          const SizedBox(height: 16),
        ],
      );
    },
  );
}
)
                .hasMatch(value?.trim() ?? '') ? null : 'Enter a valid email address.',
          )),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            FilledButton(onPressed: () {
              if (form.currentState!.validate()) Navigator.pop(context, address.trim());
            }, child: const Text('Save and open email')),
          ],
        ),
      );
      if (result == null || !mounted) return;
      address = result;
      await _prefs.setString(key, address);
    }
    var identity = '';
    try { identity = await driverNumberEmailLine(); } catch (_) { /* Optional identity. */ }
    if (!mounted) return;
    final body = 'Hi Jay,\n\nPlease could you check the following discrepancies between my payroll timesheet and my Roster Buddy records?\n\n'
        '$details\n\nCould you confirm which entries are correct and arrange any necessary amendments?\n\nThanks'
        '${identity.isEmpty ? '' : '\n$identity'}';
    final uri = Uri.parse('mailto:$address?subject=${Uri.encodeComponent('Timesheet discrepancies')}&body=${Uri.encodeComponent(body)}');
    try {
      if (!await launchUrl(uri, webOnlyWindowName: '_self')) _notice('Could not open your email app.');
    } catch (_) {
      _notice('Could not open your email app.');
    }
  }

  String _emailDetails(TimesheetAttendanceRow row) =>
      '${displayDate(DateTime.parse(row.date))}\nTimesheet:\n${_payrollText(row)}\n'
      'Roster Buddy:\n${_rosterText(row.date)}\n'
      'Difference: ${_payrollStatuses[_rowId(row)] ?? 'Review required'}';

  Widget _comparisonCard(TimesheetAttendanceRow row) {
    final id = _rowId(row);
    final mismatch = _discrepancies.contains(id);
    final status = _payrollStatuses[id] ?? 'Review required';
    return Card(child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${displayDate(DateTime.parse(row.date))} · ${row.type == 'RW' ? 'Rest-day working' : 'Overtime'}',
            style: Theme.of(context).textTheme.titleMedium),
        Text(status, style: TextStyle(color: mismatch
            ? Theme.of(context).colorScheme.error : Theme.of(context).colorScheme.onSurface)),
        const SizedBox(height: 8),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Timesheet', style: TextStyle(fontWeight: FontWeight.bold)),
            Text(_payrollText(row)),
          ])),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Roster Buddy', style: TextStyle(fontWeight: FontWeight.bold)),
            Text(_rosterText(row.date)),
          ])),
        ]),
        if (mismatch)
          TextButton.icon(onPressed: () => _emailJay(_emailDetails(row)),
            icon: const Icon(Icons.email_outlined), label: const Text('Email Jay about discrepancy')),
      ]),
    ));
  }

  @override
  void initState() {
    super.initState();
    if (widget.initialScanPages != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _checkSelectedPages();
      });
    }
  }

  Future<void> _checkSelectedPages({bool reload = false}) async {
    final pages = widget.initialScanPages;
    if (pages == null || _scanning) return;
    setState(() {
      _scanning = true;
      _scanSummary = null;
      _checkedScan = false;
      _payrollRows = [];
      _payrollStatuses = {};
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
      _confirmed.clear();
      _entries = _load();
    }
  }

  Future<List<_OvertimeEntry>> _load() async {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day - 55);
    Map<String, Duty> allocated = {};
    final duties = await DutyResolver().getResolvedDutiesForRange(
      start, now,
      onRosterVersions: (_, allocations) => allocated = allocations,
    );
    final entries = <_OvertimeEntry>[];
    for (final entry in duties.entries) {
      final duty = entry.value;
      final booking = allocated[entry.key];
      if (duty.rawText != 'edited_times' || !dutyFinishedAt(duty, now) ||
          booking == null || !booking.dutyType.countsAsWorking) continue;
      final bookedMinutes = dutyMinutes(booking);
      final actualMinutes = dutyMinutes(duty);
      if (bookedMinutes == null || actualMinutes == null || actualMinutes <= bookedMinutes) continue;
      final minutes = actualMinutes - bookedMinutes;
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
        deferredUntil: review?[1] == 'pending' ? DateTime.tryParse(review![2]) : null,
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
        status == 'pending' ? detail : '',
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
          ('manager', 'Follow up with manager'),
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
        final uri = Uri.parse('mailto:?subject=${Uri.encodeComponent('Overtime query · ${displayDate(entry.duty.date)}')}'
            '&body=${Uri.encodeComponent('Please can you check my overtime for ${displayDate(entry.duty.date)}? '
                'The ${entry.source} sheet booked me off at ${entry.booking.bookOff}. '
                'My recorded book-off was ${entry.duty.bookOff}, with ${entry.amendedMinutes ?? entry.minutes} overtime minutes to check.')}');
        try {
          if (!await launchUrl(uri, webOnlyWindowName: '_self')) _notice('Could not open your email app.');
        } catch (_) {
          _notice('Could not open your email app.');
        }
      }
      if (mounted) {
        await _save(entry, 'pending', followingTuesday(DateTime.now()).toIso8601String());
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
          : [await SmartScanEngine.recogniseImage(bytes: bytes, fileName: file.name)];
      if (!mounted) return;
      await _confirmPages(pages, pending);
    } catch (_) {
      _notice('Could not read this timesheet. You can still review entries manually.');
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _confirmPages(List<SmartScanResult> pages,
      List<_OvertimeEntry> pending) async {
      final rows = <TimesheetAttendanceRow>{
        for (final page in pages) ...timesheetAttendanceRows(page.fullText),
        for (final page in pages)
          ...timesheetAttendanceRows(SmartScanPageTextReconstructor.reconstruct(page)),
        for (final page in pages) ...timesheetAttendanceRows(page.alternateText),
        for (final page in pages)
          for (final reading in page.additionalReadings)
            ...timesheetAttendanceRows(reading),
      }.toList()..sort((a, b) => b.date.compareTo(a.date));
      final overtime = rows.where((row) => row.type == 'O').toList();
      final restDays = rows.where((row) => row.type == 'RW').toList();
      final statuses = <String, String>{};
      var matched = 0;
      for (final entry in pending) {
        if (!mounted) return;
        final date = payDateKey(entry.duty.date);
        final candidates = overtime.where((row) => row.date == date).toList();
        if ((entry.amendedMinutes == null || entry.amendedMinutes == entry.minutes) &&
            candidates.length == 1 && candidates.single.plannedOn == entry.booking.bookOn &&
            candidates.single.plannedOff == entry.booking.bookOff &&
            candidates.single.workedOn == entry.duty.bookOn &&
            candidates.single.workedOff == entry.duty.bookOff &&
            await _save(entry, 'confirmed')) {
          matched++;
          statuses[date] = 'Confirmed against recorded overtime';
        }
      }
      final dates = rows.map((row) => row.date).toList()..sort();
      if (dates.isNotEmpty) {
        try {
          Map<String, Duty> allocated = {};
          final duties = await DutyResolver().getResolvedDutiesForRange(
            DateTime.parse(dates.first), DateTime.parse(dates.last),
            onRosterVersions: (_, allocations) => allocated = allocations,
          );
          for (final row in overtime) {
            if (overtime.where((other) => other.date == row.date).length > 1) {
              statuses[row.date] = 'Conflicting scan readings — review original';
              continue;
            }
            if (statuses.containsKey(row.date)) continue;
            final booking = allocated[row.date];
            final duty = duties[row.date];
            final saved = await _prefs.getStringList(
              'pay.${widget.userId}.timesheet-confirmed.${row.date}.review');
            final signature = '${row.workedOn}|${row.workedOff}|${row.plannedOn}|${row.plannedOff}|${timesheetExtraMinutes(row)}';
            if (saved != null && saved.length == 4 && saved[0] == signature &&
                (saved[1] == 'confirmed' || saved[1] == 'denied')) {
              statuses[row.date] = saved[1] == 'confirmed'
                  ? 'Previously confirmed' : 'Previously denied — review if needed';
            } else if (booking?.bookOn == row.plannedOn &&
                booking?.bookOff == row.plannedOff) {
              statuses[row.date] = duty?.bookOn == row.workedOn &&
                  duty?.bookOff == row.workedOff
                  ? 'Roster and worked times match — review payroll entry'
                  : 'Booked times match — check recorded worked times';
            } else {
              statuses[row.date] = 'Check roster booking and worked times';
            }
          }
        } catch (_) {
          // Keep parsed payroll evidence available even when roster lookup fails.
        }
      }
      final summary = rows.isEmpty
          ? 'No overtime or rest-day working rows could be read. Check the original or upload a clearer scan; this does not mean there is no overtime.'
          : '${overtime.length} overtime and ${restDays.length} rest-day working rows found. $matched overtime confirmed automatically. Other entries need review.';
      if (mounted) setState(() {
        _scanSummary = summary;
        _checkedScan = true;
        _payrollRows = rows;
        _payrollStatuses = statuses;
      });
      _notice(summary);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<_OvertimeEntry>>(
    future: _entries,
    builder: (context, snapshot) {
      final pending = (snapshot.data ?? [])
          .where((entry) => !_confirmed.contains(_key(entry.duty)))
          .toList();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.schedule, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Overtime to confirm',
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
          const Text('Check recorded overtime against Tuesday’s timesheet.'),
          if (widget.initialScanPages != null) ...[
            if (_scanning) const Text('Checking selected timesheet…'),
            if (_scanSummary != null) Text(_scanSummary!),
            OutlinedButton.icon(
              onPressed: _scanning ? null : () => _checkSelectedPages(reload: true),
              icon: const Icon(Icons.refresh),
              label: const Text('Check selected timesheet again'),
            ),
          ] else if ((pending.isNotEmpty || widget.showUploadWhenEmpty) &&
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
          else if (pending.isEmpty && !_checkedScan)
            const ListTile(title: Text('No locally recorded overtime awaiting confirmation.'))
          else
            for (final entry in pending)
              Card(
                child: ListTile(
                  onTap: _saving.contains(_key(entry.duty)) || _scanning ? null : () => _review(entry),
                  title: Text('${displayDate(entry.duty.date)} · ${entry.amendedMinutes ?? entry.minutes} min overtime'),
                  subtitle: Text('${entry.source} book-off ${entry.booking.bookOff} · Recorded ${entry.duty.bookOff}\n'
                      'Check Tuesday ${displayDate(entry.deferredUntil ?? followingTuesday(entry.duty.date))}'),
                  trailing: const Icon(Icons.chevron_right),
                ),
              ),
          if (_payrollRows.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text('Payroll timesheet entries',
                style: Theme.of(context).textTheme.titleMedium),
            const Text('Payroll evidence is shown separately from your recorded pay estimate.'),
            for (final row in _payrollRows)
              Card(child: ListTile(
                title: Text('${displayDate(DateTime.parse(row.date))} · '
                    '${row.type == 'RW' ? 'Rest-day working' : '${timesheetExtraMinutes(row)} min overtime'}'),
                subtitle: Text(row.type == 'RW'
                    ? 'Worked ${row.workedOn}–${row.workedOff} · check RDW against pay calculator'
                    : 'Booked ${row.plannedOn}–${row.plannedOff} · Worked ${row.workedOn}–${row.workedOff}\\n'
                      '${_payrollStatuses[row.date] ?? 'Review against recorded duty'}'),
              )),
          ],
          const SizedBox(height: 16),
        ],
      );
    },
  );
}
