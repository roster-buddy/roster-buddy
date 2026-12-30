import 'dart:async';
import 'package:flutter/material.dart';

final rosterSyncStatus = ValueNotifier<({bool checking, bool ok, DateTime? last})>(
  (checking: false, ok: false, last: null),
);

class RosterSyncIndicator extends StatefulWidget {
  const RosterSyncIndicator({super.key, required this.controller, this.inline = false});
  final bool inline;
  final RosterNavigationController controller;
  @override
  State<RosterSyncIndicator> createState() => _RosterSyncIndicatorState();
}

class _RosterSyncIndicatorState extends State<RosterSyncIndicator> {
  Timer? _hideTimer;
  bool _showTime = false;
  bool _wasFailed = false;
  @override
  void initState() {
    super.initState();
    rosterSyncStatus.addListener(_changed);
  }
  void _changed() {
    final status = rosterSyncStatus.value;
    final failed = !status.checking && !status.ok;
    if (failed && !_wasFailed && status.last != null) {
      _hideTimer?.cancel();
      setState(() => _showTime = true);
      _hideTimer = Timer(const Duration(seconds: 5), () {
        if (mounted) setState(() => _showTime = false);
      });
    } else if (!failed && _showTime) {
      _hideTimer?.cancel();
      setState(() => _showTime = false);
    }
    _wasFailed = failed;
  }
  @override
  void dispose() {
    rosterSyncStatus.removeListener(_changed);
    _hideTimer?.cancel();
    super.dispose();
  }
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: rosterSyncStatus,
    builder: (context, status, _) {
      final label = status.checking ? 'Synchronising saved roster' : status.ok ? 'Saved roster up to date' : 'Roster sync not confirmed';
      final last = status.last?.toLocal().toString().substring(0, 16) ?? 'Not yet confirmed';
      final button = Semantics(label: label, button: true, child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.controller.observer.navigator?.push<void>(DialogRoute<void>(context: widget.controller.observer.navigator!.context, builder: (context) => AlertDialog(title: Text(label), content: Text('Last successful sync: $last'), actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Close'))]))), child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 16, vertical: widget.inline ? 8 : 4),
          child: SizedBox(width: 16, height: widget.inline ? 32 : 16, child: Stack(alignment: Alignment.center, clipBehavior: Clip.none, children: [
            if (_showTime && !status.checking && !status.ok && status.last != null)
              Positioned(
                left: widget.inline ? -13 : -48,
                width: 42,
                top: widget.inline ? 24 : 0,
                height: 14,
                child: FittedBox(fit: BoxFit.scaleDown, child: Text(
                  status.last!.toLocal().toString().substring(11, 16),
                  style: const TextStyle(fontSize: 12),
                )),
              ),
            if (status.checking) const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.orange, strokeWidth: 2)) else Icon(Icons.circle, size: 16, color: status.ok ? Colors.green : Colors.red),
          ])),
        )));
      if (widget.inline) return button;
      return Material(color: Theme.of(context).colorScheme.surface,
        child: SafeArea(bottom: false, child: Align(
          alignment: Alignment.centerRight, child: button,
        )),
      );
    },
  );
}

/// One tab bar outside the Navigator, so routes and modal sheets share it.
class RosterNavigationController extends ChangeNotifier {
  RosterNavigationController() {
    observer = _RosterRouteObserver(_scheduleRefresh);
  }

  late final NavigatorObserver observer;
  Route<dynamic>? _home;
  Object? _owner;
  Future<void> Function(int)? _select;
  int _index = 0;
  bool _returningHome = false;
  bool _disposed = false;
  bool _refreshScheduled = false;

  bool get active => _home?.isActive == true && _select != null;
  bool get _showSeparateStatus {
    final top = (observer as _RosterRouteObserver).top;
    return active && top is PageRoute && top != _home;
  }
  int get index => _index;

  void register(Object owner, Route<dynamic> route, int index,
      Future<void> Function(int) select) {
    if (_disposed) return;
    final changed = _owner != owner || _home != route || _index != index;
    _owner = owner;
    _home = route;
    _index = index;
    _select = select;
    if (changed) _scheduleRefresh();
  }

  void unregister(Object owner) {
    if (_owner != owner) return;
    _owner = null;
    _home = null;
    _select = null;
    _scheduleRefresh();
  }

  void _scheduleRefresh() {
    if (_disposed || _refreshScheduled) return;
    _refreshScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshScheduled = false;
      if (!_disposed) notifyListeners();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Follow normal Back/PopScope rules. Never force-dismiss a protected
  /// confirmation or an in-flight save to get back to the main tabs.
  Future<void> navigate(int destination) async {
    final home = _home;
    final owner = _owner;
    final navigator = home?.navigator;
    if (_returningHome || home == null || navigator == null || !active) return;
    _returningHome = true;
    try {
      final routeObserver = observer as _RosterRouteObserver;
      while (active && _owner == owner && !home.isCurrent) {
        final before = routeObserver.top;
        if (before == null || before == home || !before.isCurrent) return;
        if (!await navigator.maybePop()) return;
        // A vetoed pop can also return true. Check the actual route after
        // the frame, once the sheet and its observer have both updated.
        await WidgetsBinding.instance.endOfFrame;
        if (before.isCurrent) return;
      }
    } finally {
      _returningHome = false;
    }
    // Upload can remain pending throughout the native picker and scan review.
    // Only serialise the pops. A pending tab must never lock the other tabs.
    if (active && _owner == owner && home.isCurrent) {
      await _select?.call(destination);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class _RosterRouteObserver extends NavigatorObserver {
  _RosterRouteObserver(this.onChanged);
  final VoidCallback onChanged;
  Route<dynamic>? top;

  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    top = topRoute;
    onChanged();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    onChanged();
  }
}

class RosterNavigationScope extends InheritedWidget {
  const RosterNavigationScope({super.key, required this.controller, required super.child});
  final RosterNavigationController controller;

  static RosterNavigationController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RosterNavigationScope>()?.controller;

  @override
  bool updateShouldNotify(RosterNavigationScope oldWidget) =>
      oldWidget.controller != controller;
}

class RosterNavigationBar extends StatelessWidget {
  const RosterNavigationBar({super.key, required this.index, required this.onSelected});
  final int index;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) => NavigationBar(
    selectedIndex: index,
    onDestinationSelected: onSelected,
    // Labels are always visible; redundant tooltips require a route Overlay.
    destinations: const [
      NavigationDestination(tooltip: '', icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Home'),
      NavigationDestination(tooltip: '', icon: Icon(Icons.calendar_month_outlined), selectedIcon: Icon(Icons.calendar_month), label: 'Calendar'),
      NavigationDestination(tooltip: '', icon: Icon(Icons.upload_file_outlined), selectedIcon: Icon(Icons.upload_file), label: 'Upload'),
      NavigationDestination(tooltip: '', icon: Icon(Icons.flight_takeoff), selectedIcon: Icon(Icons.flight), label: 'Annual Leave'),
      NavigationDestination(tooltip: '', icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings), label: 'Settings'),
    ],
  );
}

class RosterNavigationHost extends StatelessWidget {
  const RosterNavigationHost({super.key, required this.controller, required this.child});
  final RosterNavigationController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) => RosterNavigationScope(
    controller: controller,
    child: AnimatedBuilder(
      animation: controller,
      child: child,
      builder: (context, navigator) {
        final media = MediaQuery.of(context);
        // The keyboard temporarily occupies the bottom of the screen;
        // keep editing space and bring the bar back as soon as it closes.
        final showBar = controller.active && media.viewInsets.bottom == 0;
        final navMedia = showBar ? media.removePadding(removeBottom: true) : media;
        return Column(children: [
          if (controller._showSeparateStatus) RosterSyncIndicator(controller: controller),
          // Always retain the same Navigator ancestry and its route stack.
          Expanded(child: MediaQuery(data: navMedia, child: navigator!)),
          if (showBar) RosterNavigationBar(
            index: controller.index, onSelected: controller.navigate,
          ),
        ]);
      },
    ),
  );
}
