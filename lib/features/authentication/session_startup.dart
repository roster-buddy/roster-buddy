import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/services/duty_resolver.dart';
import '../../core/widgets/roster_navigation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'access_pending_screen.dart';
import 'app_access_service.dart';
import 'home_screen.dart';
import 'initial_setup_screen.dart';
import 'welcome_screen.dart';

/// Restores the saved session before deciding which screen to display.
class SessionStartup extends StatefulWidget {
  const SessionStartup({super.key, this.loadDestination});

  final Future<Widget> Function()? loadDestination;

  @override
  State<SessionStartup> createState() => _SessionStartupState();
}

class _SessionStartupState extends State<SessionStartup> {
  late Future<Widget> _destination;
  bool _reconnecting = false;
  Timer? _syncTimer;
  bool _syncing = false;

  void _startSync(String userId) {
    _syncTimer?.cancel();
    unawaited(_sync(userId));
    _syncTimer = Timer.periodic(const Duration(seconds: 60), (_) => unawaited(_sync(userId)));
  }

  Future<void> _sync(String userId) async {
    if (_syncing || !mounted || Supabase.instance.client.auth.currentUser?.id != userId) return;
    _syncing = true;
    rosterSyncStatus.value = (checking: true, ok: false, last: rosterSyncStatus.value.last);
    try {
      final ok = await _saveOfflineRoster(userId);
      if (mounted && Supabase.instance.client.auth.currentUser?.id == userId) {
        rosterSyncStatus.value = (checking: false, ok: ok, last: ok ? DateTime.now() : rosterSyncStatus.value.last);
      }
    } on http.ClientException {
      await _useSavedRoster(userId);
    } on TimeoutException {
      await _useSavedRoster(userId);
    } on AuthRetryableFetchException {
      await _useSavedRoster(userId);
    } finally {
      _syncing = false;
    }
  }

  Future<void> _useSavedRoster(String userId) async {
    if (!mounted || Supabase.instance.client.auth.currentUser?.id != userId) return;
    rosterSyncStatus.value = (checking: false, ok: false, last: rosterSyncStatus.value.last);
    final saved = await _readOfflineRoster(userId);
    if (!mounted || saved == null || Supabase.instance.client.auth.currentUser?.id != userId) return;
    _syncTimer?.cancel();
    setState(() => _destination = Future.value(_OfflineRosterScreen(snapshot: saved, onRetry: _reconnect)));
  }

  @override
  void dispose() {
    _syncTimer?.cancel();
    super.dispose();
  }

  Future<void> _reconnect() async {
    if (_reconnecting || !mounted) return;
    _reconnecting = true;
    try {
      final next = await _load();
      if (mounted && next is! _OfflineRosterScreen) {
        setState(() => _destination = Future.value(next));
      }
    } catch (_) {
      // Keep the saved screen visible during a failed reconnect.
    } finally {
      _reconnecting = false;
    }
  }

  @override
  void initState() {
    super.initState();
    _destination = _load();
  }

  Future<Widget> _load() async {
    if (widget.loadDestination != null) {
      return widget.loadDestination!();
    }
    final client = Supabase.instance.client;
    var session = client.auth.currentSession;
    if (session == null) return const WelcomeScreen();
    final userId = session.user.id;
    try {
    if (session.isExpired) {
      session = (await client.auth.refreshSession()).session;
    }
    if (session == null) return const WelcomeScreen();

    final accessStatus = await const AppAccessService().currentStatus();
    if (accessStatus != AppAccessStatus.approved) {
      await (await SharedPreferences.getInstance()).remove('offline_roster_$userId');
      return AccessPendingScreen(status: accessStatus);
    }

    final profile = await client.from('driver_profiles')
        .select('setup_completed').eq('user_id', session.user.id).maybeSingle();
    if (profile?['setup_completed'] == true) {
      _startSync(userId);
      return const HomeScreen();
    }
    await (await SharedPreferences.getInstance()).remove('offline_roster_$userId');
    return const InitialSetupScreen();
    } catch (error) {
      if (error is! http.ClientException && error is! TimeoutException &&
          error is! AuthRetryableFetchException) rethrow;
      if (client.auth.currentUser?.id != userId) rethrow;
      final saved = await _readOfflineRoster(userId);
      if (saved == null) rethrow;
      return _OfflineRosterScreen(snapshot: saved, onRetry: _reconnect);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Widget>(
      future: _destination,
      builder: (context, snapshot) {
        if (snapshot.hasData) return snapshot.data!;
        if (snapshot.hasError) {
          // A network failure must not discard the persisted session.
          return Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Could not restore your sign-in. Check your connection and retry.'),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () => setState(() { _destination = _load(); }),
                    child: const Text('Retry'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).pushReplacement(
                      MaterialPageRoute<void>(builder: (_) => const WelcomeScreen()),
                    ),
                    child: const Text('Go to sign in'),
                  ),
                ],
              ),
            ),
          );
        }
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      },
    );
  }
}

Future<bool> _saveOfflineRoster(String userId) async {
  try {
    final client = Supabase.instance.client;
    final expiry = await const AppAccessService().subscriptionExpiry();
    final now = DateTime.now();
    if (expiry != null && !expiry.isAfter(now)) return false;
    final start = DateTime(now.year, now.month, 1);
    final end = DateTime(now.year, now.month + 3, 0);
    final duties = await DutyResolver().getResolvedDutiesForRange(start, end);
    if (client.auth.currentUser?.id != userId ||
        await const AppAccessService().currentStatus() != AppAccessStatus.approved ||
        client.auth.currentUser?.id != userId) return false;
    final prefs = await SharedPreferences.getInstance();
    if (client.auth.currentUser?.id != userId) return false;
    return await prefs.setString('offline_roster_$userId', jsonEncode({
      'checked': now.toIso8601String(),
      'expiry': expiry?.toIso8601String(),
      'rows': duties.entries.map((entry) => {
        'date': entry.key,
        'type': entry.value.dutyType.name,
        'label': entry.value.displayTurnLabel ?? entry.value.dutyType.name,
        'on': entry.value.bookOn,
        'off': entry.value.bookOff,
      }).toList()..sort((a,b) => (a['date'] as String).compareTo(b['date'] as String)),
    }));
  } on http.ClientException {
    rethrow;
  } on TimeoutException {
    rethrow;
  } on AuthRetryableFetchException {
    rethrow;
  } catch (_) {
    // An unsuccessful refresh must not replace the last complete snapshot.
    return false;
  }
}

Future<Map<String, dynamic>?> _readOfflineRoster(String userId) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('offline_roster_$userId');
    if (raw == null) return null;
    final data = jsonDecode(raw) as Map<String, dynamic>;
    final checked = DateTime.parse(data['checked'] as String);
    final now = DateTime.now();
    final expiry = DateTime.tryParse(data['expiry'] as String? ?? '');
    if (now.isBefore(checked) || now.difference(checked) > const Duration(hours: 24) ||
        (expiry != null && !expiry.isAfter(now))) return null;
    return data;
  } catch (_) { return null; }
}

class _OfflineRosterScreen extends StatefulWidget {
  const _OfflineRosterScreen({required this.snapshot, required this.onRetry});
  final Map<String, dynamic> snapshot;
  final Future<void> Function() onRetry;
  @override
  State<_OfflineRosterScreen> createState() => _OfflineRosterScreenState();
}

class _OfflineRosterScreenState extends State<_OfflineRosterScreen> {
  DateTime selected = DateUtils.dateOnly(DateTime.now());
  late DateTime month = DateTime(selected.year, selected.month);
  int tab = 0;
  bool showTime = true;
  Timer? timer;
  Timer? reconnectTimer;
  bool checking = false;

  Future<void> reconnect() async {
    if (checking || !mounted) return;
    setState(() => checking = true);
    try {
      await widget.onRetry();
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }
  @override
  void initState() {
    super.initState();
    reconnectTimer = Timer.periodic(const Duration(seconds: 20), (_) => unawaited(reconnect()));
    timer = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => showTime = false);
    });
  }
  @override
  void dispose() {
    timer?.cancel();
    reconnectTimer?.cancel();
    super.dispose();
  }
  String keyFor(DateTime d) => d.toIso8601String().substring(0,10);
  Map<String, dynamic> get rows => {
    for (final row in widget.snapshot['rows'] as List<dynamic>)
      row['date'] as String: row,
  };
  String label(dynamic row) {
    if (row == null) return 'No saved duty';
    return switch (row['label']) {
      'restDay' => 'Rest day',
      'annualLeave' => 'Annual leave',
      'unavailable' => 'Unavailable',
      'working' => 'Working',
      'training' => 'Training',
      _ => row['label'].toString(),
    };
  }
  Color colour(dynamic row) {
    final type = row?['type'] ?? row?['label'];
    if (type == 'annualLeave') return Colors.red.shade700;
    if (type == 'unavailable') return Colors.amber.shade800;
    if (type == 'restDay' || row == null) return Colors.grey.shade700;
    return Colors.green.shade700;
  }
  Widget dutyCard(DateTime date) {
    final row = rows[keyFor(date)];
    return Card(color: colour(row), child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(MaterialLocalizations.of(context).formatFullDate(date),
          style: const TextStyle(color: Colors.white)),
        const SizedBox(height: 12),
        Text(row?['on'] == null ? label(row) : "${row['on']} – ${row['off'] ?? ''}",
          style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.bold)),
        if (row?['on'] != null) Text(label(row), style: const TextStyle(color: Colors.white)),
      ]),
    ));
  }
  @override
  Widget build(BuildContext context) {
    final checked = DateTime.parse(widget.snapshot['checked'] as String).toLocal();
    final local = MaterialLocalizations.of(context);
    final first = DateTime(month.year, month.month);
    final offset = first.weekday % 7;
    final count = DateUtils.getDaysInMonth(month.year, month.month);
    return Scaffold(
      appBar: AppBar(title: const Text('Roster Buddy'), actions: [
        if (showTime) Center(child: Text(checked.toString().substring(11,16))),
        IconButton(
          tooltip: 'Offline – last successful check',
          icon: checking ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.orange)) : const Icon(Icons.circle, color: Colors.red, size: 16),
          onPressed: () => showDialog<void>(context: context, builder: (context) =>
            AlertDialog(title: Text(checking ? 'Checking connection' : 'Offline'), content: Text('Last checked: ${checked.toString().substring(0,16)}'),
              actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))])),
        ),
      ]),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        const Text('Offline • Read only • Check latest amendments when online.'),
        if (tab == 0) ...[
          const SizedBox(height: 12),
          dutyCard(DateUtils.dateOnly(DateTime.now())),
          const SizedBox(height: 8),
          dutyCard(DateUtils.dateOnly(DateTime.now().add(const Duration(days: 1)))),
        ] else ...[
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            IconButton(tooltip: 'Previous month', onPressed: () => setState(() => month = DateTime(month.year, month.month - 1)), icon: const Icon(Icons.chevron_left)),
            Text(local.formatMonthYear(month), style: Theme.of(context).textTheme.titleMedium),
            IconButton(tooltip: 'Next month', onPressed: () => setState(() => month = DateTime(month.year, month.month + 1)), icon: const Icon(Icons.chevron_right)),
          ]),
          Row(children: [for (final day in ['Sun','Mon','Tue','Wed','Thu','Fri','Sat'])
            Expanded(child: Center(child: Text(day)))]),
          GridView.builder(shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 7, childAspectRatio: 0.75, crossAxisSpacing: 3, mainAxisSpacing: 3),
            itemCount: offset + count,
            itemBuilder: (context, index) {
              if (index < offset) return const SizedBox.shrink();
              final date = DateTime(month.year, month.month, index - offset + 1);
              final row = rows[keyFor(date)];
              return Material(color: colour(row), borderRadius: BorderRadius.circular(6),
                child: InkWell(onTap: () => setState(() => selected = date),
                  child: Padding(padding: const EdgeInsets.all(3), child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${date.day}', style: TextStyle(color: Colors.white, fontWeight: DateUtils.isSameDay(date, selected) ? FontWeight.bold : FontWeight.normal)),
                      if (row != null) Expanded(child: Center(child: Text(
                        row['on'] == null ? label(row) : "${row['on']}\n${row['off'] ?? ''}",
                        textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 10), maxLines: 3, overflow: TextOverflow.ellipsis))),
                    ],
                  )),
                ),
              );
            }),
          dutyCard(selected),
        ],
        TextButton(onPressed: checking ? null : reconnect, child: Text(checking ? 'Checking connection…' : 'Reconnect')),
      ]),
      bottomNavigationBar: NavigationBar(selectedIndex: tab, onDestinationSelected: (value) => setState(() => tab = value),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.calendar_month), label: 'Calendar'),
        ]),
    );
  }
}
