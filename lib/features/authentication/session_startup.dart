import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/services/duty_resolver.dart';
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
      unawaited(_saveOfflineRoster(userId));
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
      return _OfflineRosterScreen(snapshot: saved, onRetry: () {
        if (mounted) setState(() { _destination = _load(); });
      });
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

Future<void> _saveOfflineRoster(String userId) async {
  try {
    final client = Supabase.instance.client;
    final expiry = await const AppAccessService().subscriptionExpiry();
    final now = DateTime.now();
    if (expiry != null && !expiry.isAfter(now)) return;
    final start = DateTime(now.year, now.month, 1);
    final end = DateTime(now.year, now.month + 3, 0);
    final duties = await DutyResolver().getResolvedDutiesForRange(start, end);
    if (client.auth.currentUser?.id != userId ||
        await const AppAccessService().currentStatus() != AppAccessStatus.approved ||
        client.auth.currentUser?.id != userId) return;
    final prefs = await SharedPreferences.getInstance();
    if (client.auth.currentUser?.id != userId) return;
    await prefs.setString('offline_roster_$userId', jsonEncode({
      'checked': now.toIso8601String(),
      'expiry': expiry?.toIso8601String(),
      'rows': duties.entries.map((entry) => {
        'date': entry.key,
        'label': entry.value.displayTurnLabel ?? entry.value.dutyType.name,
        'on': entry.value.bookOn,
        'off': entry.value.bookOff,
      }).toList()..sort((a,b) => (a['date'] as String).compareTo(b['date'] as String)),
    }));
  } catch (_) {
    // An unsuccessful refresh must not replace the last complete snapshot.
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

class _OfflineRosterScreen extends StatelessWidget {
  const _OfflineRosterScreen({required this.snapshot, required this.onRetry});
  final Map<String, dynamic> snapshot;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final checked = DateTime.parse(snapshot['checked'] as String).toLocal();
    final rows = snapshot['rows'] as List<dynamic>;
    return Scaffold(
      appBar: AppBar(title: const Text('Roster Buddy'), actions: [
        IconButton(
          tooltip: 'Offline – last successful check',
          icon: const Icon(Icons.circle, color: Colors.red, size: 16),
          onPressed: () => showDialog<void>(context: context, builder: (context) =>
            AlertDialog(title: const Text('Offline'), content: Text('Last checked: ${checked.toString().substring(0,16)}'),
              actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))])),
        ),
      ]),
      body: Column(children: [
        const Padding(padding: EdgeInsets.all(12), child: Text('Offline roster • Read only • Check latest amendments when online.')),
        TextButton(onPressed: onRetry, child: const Text('Reconnect')),
        Expanded(child: ListView.builder(itemCount: rows.length, itemBuilder: (context, index) {
          final row = rows[index] as Map<String, dynamic>;
          return ListTile(title: Text('${row['date']} • ${row['label']}'),
            subtitle: row['on'] == null ? null : Text('${row['on']} – ${row['off'] ?? ''}'));
        })),
      ]),
    );
  }
}
