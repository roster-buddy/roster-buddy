import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_build.dart';
import '../../core/widgets/roster_navigation.dart' show rosterSyncStatus;
import 'update_stub.dart' if (dart.library.js_interop) 'update_web.dart';

/// Releases are GitHub run number and attempt, not decimal numbers.
bool newerRelease(String candidate, String current) {
  final pattern = RegExp(r'^(\d+)\.(\d+)$');
  final next = pattern.firstMatch(candidate);
  final running = pattern.firstMatch(current);
  if (next == null || running == null) return false;
  for (final part in [1, 2]) {
    final a = int.tryParse(next[part]!);
    final b = int.tryParse(running[part]!);
    if (a == null || b == null) return false;
    if (a != b) return a > b;
  }
  return false;
}

/// Mounted once on the primary dashboard, alongside the roster sync.
/// Checking never blocks the first frame, roster access or pay sync.
class HomeReleaseCheck extends StatefulWidget {
  const HomeReleaseCheck({
    super.key,
    required this.online,
    required this.ready,
    this.refreshVersion = 0,
    this.current = AppBuild.number,
    this.check = checkRelease,
    this.install = installRelease,
    this.restart = restartApp,
  });

  final bool online;
  final bool ready;
  final int refreshVersion;
  final String current;
  final Future<String> Function() check;
  final Future<void> Function(String) install;
  final VoidCallback restart;

  @override
  State<HomeReleaseCheck> createState() => _HomeReleaseCheckState();
}

class _HomeReleaseCheckState extends State<HomeReleaseCheck> {
  late final AppLifecycleListener _lifecycle;
  bool _scheduled = false;
  bool _checking = false;
  bool _showing = false;
  bool _needsCheck = true;
  String? _available;
  String? _offered;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _requestCheck);
    rosterSyncStatus.addListener(_syncChanged);
  }

  @override
  void dispose() {
    rosterSyncStatus.removeListener(_syncChanged);
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(HomeReleaseCheck oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.online) _available = null;
    if (widget.online && (!oldWidget.online ||
        oldWidget.refreshVersion != widget.refreshVersion)) {
      _needsCheck = true;
    }
  }

  void _syncChanged() {
    // The saved roster refreshes independently of the dashboard. Check on
    // success even when it has no changes and Home never rebuilds.
    final sync = rosterSyncStatus.value;
    if (sync.ok && !sync.checking && sync.last != null) _requestCheck();
  }

  void _requestCheck() {
    _needsCheck = true;
    _afterFrame();
  }

  void _afterFrame() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) unawaited(_run());
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  bool get _active => mounted && widget.online &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  Future<void> _run() async {
    if (!_active || _checking || _showing) return;
    if (_needsCheck) {
      _needsCheck = false;
      _checking = true;
      try {
        final number = await widget.check().timeout(const Duration(seconds: 10));
        // Keep a confirmed upgrade while a sheet is open, even if the
        // next request fails or another server briefly serves an older build.
        if (_active && newerRelease(number, _available ?? widget.current)) {
          _available = number;
        }
      } catch (_) {
        // A missed release check must not put the roster in offline mode.
      } finally {
        _checking = false;
        if (mounted && _needsCheck) _afterFrame();
      }
    }

    if (!mounted) return;
    final number = _available;
    if (!_active || !widget.ready || number == null ||
        number == _offered || ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    _offered = number;
    _showing = true;
    final release = widget;
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _ReleaseDialog(
          version: number,
          current: release.current,
          install: release.install,
          restart: release.restart,
        ),
      );
    } finally {
      _showing = false;
      if (mounted && _needsCheck) _afterFrame();
    }
  }

  @override
  Widget build(BuildContext context) {
    // Re-evaluate a deferred prompt when a detail page or sheet closes.
    final current = ModalRoute.isCurrentOf(context) == true;
    if (_needsCheck || (current && widget.ready && _available != null &&
        _available != _offered)) {
      _afterFrame();
    }
    return const SizedBox.shrink();
  }
}

class _ReleaseDialog extends StatefulWidget {
  const _ReleaseDialog({
    required this.version, required this.current,
    required this.install, required this.restart,
  });
  final String version;
  final String current;
  final Future<void> Function(String) install;
  final VoidCallback restart;

  @override
  State<_ReleaseDialog> createState() => _ReleaseDialogState();
}

class _ReleaseDialogState extends State<_ReleaseDialog> {
  bool _busy = false;
  String? _error;

  Future<void> _update() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // The existing installer waits for the exact version to be active
      // before the running app can safely reload.
      await widget.install(widget.version)
          .timeout(const Duration(seconds: 70));
      if (!mounted) return;
      if (ModalRoute.isCurrentOf(context) == true) {
        widget.restart();
      } else {
        setState(() => _busy = false);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Could not install the update. Check your connection and try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: AlertDialog(
      scrollable: true,
      icon: Icon(Icons.system_update_alt,
          color: Theme.of(context).colorScheme.primary),
      title: Text(_busy ? 'Updating Roster Buddy' : 'Update available'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_busy) ...[
            Text('Installing ${widget.version}… Keep Roster Buddy open.'),
            const SizedBox(height: 16),
            const LinearProgressIndicator(),
          ] else ...[
            Text('Roster Buddy ${widget.version} is available. '
                'You’re using ${widget.current}.'),
            const SizedBox(height: 12),
            const Text('Updating will reopen the app.'),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Semantics(liveRegion: true, child: Text(_error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error))),
            ],
          ],
        ],
      ),
      actions: _busy ? null : [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Later'),
        ),
        FilledButton(
          onPressed: _update,
          child: Text(_error == null ? 'Update now' : 'Try again'),
        ),
      ],
    ),
  );
}
