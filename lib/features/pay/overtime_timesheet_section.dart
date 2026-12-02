import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/formatters/roster_date_format.dart';
import '../../core/models/duty.dart';
import '../../core/services/duty_resolver.dart';
import 'roster_pay.dart';

class OvertimeTimesheetSection extends StatefulWidget {
  const OvertimeTimesheetSection({
    required this.userId,
    required this.refreshVersion,
    super.key,
  });

  final String userId;
  final int refreshVersion;

  @override
  State<OvertimeTimesheetSection> createState() => _OvertimeTimesheetSectionState();
}

typedef _OvertimeEntry = ({Duty duty, int minutes, String signature});

class _OvertimeTimesheetSectionState extends State<OvertimeTimesheetSection> {
  final _prefs = SharedPreferencesAsync();
  final _saving = <String>{};
  final _confirmed = <String>{};
  late Future<List<_OvertimeEntry>> _entries = _load();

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
    Map<String, Duty> base = {};
    Map<String, Duty> allocated = {};
    final duties = await DutyResolver().getResolvedDutiesForRange(
      start, now,
      onRosterVersions: (baseline, allocations) {
        base = baseline;
        allocated = allocations;
      },
    );
    final entries = <_OvertimeEntry>[];
    for (final entry in duties.entries) {
      final duty = entry.value;
      if (duty.rawText != 'edited_times' || !dutyFinishedAt(duty, now)) continue;
      final measured = measurePayTurn(duty, base[entry.key], allocated[entry.key]);
      if (measured.overtime == 0) continue;
      final signature = '${duty.bookOn}|${duty.bookOff}|${measured.overtime}';
      if (await _prefs.getString(_key(duty)) != signature) {
        entries.add((duty: duty, minutes: measured.overtime, signature: signature));
      }
    }
    return entries..sort((a, b) => b.duty.date.compareTo(a.duty.date));
  }

  Future<void> _confirm(_OvertimeEntry entry) async {
    final key = _key(entry.duty);
    setState(() => _saving.add(key));
    try {
      await _prefs.setString(key, entry.signature);
      if (mounted) setState(() => _confirmed.add(key));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save timesheet confirmation.')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving.remove(key));
    }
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
          Text('Overtime to confirm', style: Theme.of(context).textTheme.titleLarge),
          const Text('Check your recorded overtime against Tuesday’s timesheet.'),
          if (snapshot.connectionState == ConnectionState.waiting)
            const LinearProgressIndicator()
          else if (snapshot.hasError)
            const ListTile(title: Text('Could not load overtime. Pull down to retry.'))
          else if (pending.isEmpty)
            const ListTile(title: Text('No overtime to confirm.'))
          else
            for (final entry in pending)
              Card(
                child: CheckboxListTile(
                  value: false,
                  onChanged: _saving.contains(_key(entry.duty))
                      ? null : (_) => _confirm(entry),
                  title: Text('${displayDate(entry.duty.date)} · ${entry.minutes ~/ 60}h ${entry.minutes % 60}m overtime'),
                  subtitle: Text('Book-off ${entry.duty.bookOff} · Confirmed on timesheet'),
                ),
              ),
          const SizedBox(height: 16),
        ],
      );
    },
  );
}
