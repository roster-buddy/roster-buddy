import 'package:flutter/material.dart';

/// Keeps the shift summary above the keyboard instead of behind it.
class DayDetailsPanel extends StatelessWidget {
  const DayDetailsPanel({
    super.key,
    required this.summary,
    required this.body,
    required this.actions,
  });

  final Widget summary;
  final List<Widget> body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return LayoutBuilder(builder: (context, constraints) {
      final available = (constraints.maxHeight - keyboard)
          .clamp(0.0, constraints.maxHeight);
      final preferred = MediaQuery.sizeOf(context).height * 0.88;
      return Padding(
        padding: EdgeInsets.only(bottom: keyboard),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: available < preferred ? available : preferred,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 2, 10, 2),
                  child: Row(children: [
                    const Expanded(child: Text('Day details',
                        style: TextStyle(fontWeight: FontWeight.w800))),
                    IconButton(
                      tooltip: 'Close day details',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ]),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: summary,
                ),
                const SizedBox(height: 8),
                Expanded(child: SingleChildScrollView(
                  physics: const ClampingScrollPhysics(),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: body,
                  ),
                )),
                // Leave room for editing; day actions return when typing ends.
                if (keyboard == 0) Container(
                  decoration: const BoxDecoration(border: Border(
                    top: BorderSide(color: Color(0xFFE0E5EA)))),
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < actions.length; i++) ...[
                        if (i > 0) const SizedBox(height: 8),
                        actions[i],
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    });
  }
}


/// Calendar-day navigation uses local calendar dates, not 24-hour durations,
/// so it also works across month, year and daylight-saving boundaries.
class DayNavigationHeader extends StatelessWidget {
  const DayNavigationHeader({
    super.key,
    required this.date,
    required this.onPrevious,
    required this.onNext,
  });

  final DateTime date;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    const weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    const months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
    return Row(children: [
      IconButton(
        tooltip: 'Previous day',
        onPressed: onPrevious,
        icon: const Icon(Icons.chevron_left),
      ),
      Expanded(child: Text(
        '${weekdays[date.weekday - 1]} ${date.day} ${months[date.month - 1]} ${date.year}',
        textAlign: TextAlign.center,
        style: TextStyle(
          color: Theme.of(context).colorScheme.onSurface,
          fontSize: 18,
          fontWeight: FontWeight.w800,
        ),
      )),
      IconButton(
        tooltip: 'Next day',
        onPressed: onNext,
        icon: const Icon(Icons.chevron_right),
      ),
    ]);
  }
}

/// Changes the contents of a single open day sheet. Never render the previous
/// day's duty or action callbacks while a new date is loading.
class DayDetailsNavigator<T> extends StatefulWidget {
  const DayDetailsNavigator({
    super.key,
    required this.initialDate,
    required this.initialData,
    required this.loadDay,
    required this.builder,
  });

  final DateTime initialDate;
  final T initialData;
  final Future<T> Function(DateTime) loadDay;
  final Widget Function(BuildContext, DateTime, T, VoidCallback, VoidCallback,
      ValueChanged<bool>) builder;

  @override
  State<DayDetailsNavigator<T>> createState() => _DayDetailsNavigatorState<T>();
}

class _DayDetailsNavigatorState<T> extends State<DayDetailsNavigator<T>> {
  late DateTime _date = widget.initialDate;
  late T _data = widget.initialData;
  bool _loading = false;
  bool _failed = false;
  bool _navigationEnabled = true;
  double _horizontalDistance = 0;

  void _setNavigationEnabled(bool enabled) {
    if (mounted && _navigationEnabled != enabled) {
      setState(() => _navigationEnabled = enabled);
    }
  }

  void _move(int offset) {
    if (!_navigationEnabled || _loading) return;
    _load(DateTime(_date.year, _date.month, _date.day + offset));
  }

  Future<void> _load(DateTime date) async {
    if (_loading) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _date = date;
      _loading = true;
      _failed = false;
    });
    try {
      final data = await widget.loadDay(date).timeout(const Duration(seconds: 30));
      if (!mounted) return;
      setState(() {
        _data = data;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _failed = true;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading || _failed) {
      return DayDetailsPanel(
        summary: DayNavigationHeader(
          date: _date,
          onPrevious: _loading ? null : () => _move(-1),
          onNext: _loading ? null : () => _move(1),
        ),
        body: [
          const SizedBox(height: 24),
          if (_loading)
            const Center(child: CircularProgressIndicator())
          else ...[
            const Text('Could not load this day. Please try again.', textAlign: TextAlign.center),
            TextButton(onPressed: () => _load(_date), child: const Text('Retry')),
          ],
        ],
        actions: const [],
      );
    }
    // Recreate the day-specific state (edit controllers, job-card future,
    // notes, document links and history) whenever the date changes.
    final canSwipe = _navigationEnabled && MediaQuery.viewInsetsOf(context).bottom == 0;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: canSwipe ? (_) => _horizontalDistance = 0 : null,
      onHorizontalDragUpdate: canSwipe
          ? (details) => _horizontalDistance += details.primaryDelta ?? 0
          : null,
      onHorizontalDragCancel: canSwipe ? () => _horizontalDistance = 0 : null,
      onHorizontalDragEnd: canSwipe ? (details) {
        final distance = _horizontalDistance;
        _horizontalDistance = 0;
        final velocity = details.primaryVelocity ?? 0;
        // Ignore small accidental movements; allow a deliberate drag or flick.
        if (distance.abs() >= 55 ||
            (distance.abs() >= 16 && velocity.abs() >= 450 &&
                distance.sign == velocity.sign)) {
          _move(distance < 0 ? 1 : -1);
        }
      } : null,
      child: KeyedSubtree(
        key: ValueKey(_date),
        child: widget.builder(context, _date, _data, () => _move(-1),
            () => _move(1), _setNavigationEnabled),
      ),
    );
  }
}

class DayActionTile extends StatelessWidget {
  const DayActionTile({super.key, required this.icon, required this.label,
    this.onTap, this.destructive = false, this.positive = false});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool destructive;
  final bool positive;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final foreground = destructive || positive ? Colors.white : colors.onSurface;
    // Explicit line breaks keep full labels readable in all three columns.
    // FittedBox only scales down if necessary (narrow screens/large text).
    final displayLabel = switch (label) {
      'Roster History' => 'Roster\nHistory',
      'Request Annual Leave' => 'Request\nAnnual Leave',
      'Remove RDW Request' => 'Remove RDW\nRequest',
      'Allocate Shift – RDW' => 'Allocate Shift\n– RDW',
      'Apply for RDW' => 'Apply for\nRDW',
      _ when label.startsWith('Documents (') =>
          label.replaceFirst(' (', '\n('),
      _ => label,
    };
    return SizedBox(height: 88, child: Material(
      color: destructive ? const Color(0xFFD34242) :
        positive ? const Color(0xFF2E7D32) :
        dark ? const Color(0xFF192A3B) : colors.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, color: destructive || positive ? Colors.white : colors.primary, size: 25),
            const SizedBox(height: 5),
            Expanded(child: Center(child: SizedBox(
              width: double.infinity,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(displayLabel, semanticsLabel: label,
                  textAlign: TextAlign.center, softWrap: false,
                  style: TextStyle(color: foreground, fontSize: 12,
                    fontWeight: FontWeight.w700, height: 1.15)),
              ),
            ))),
          ]),
        ),
      ),
    ));
  }
}

class RestDayActionTiles extends StatelessWidget {
  const RestDayActionTiles({super.key, required this.pending,
    required this.onRequest, required this.onAllocate});
  final bool pending;
  final VoidCallback onRequest;
  final VoidCallback onAllocate;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: 6),
      Row(children: [
        Expanded(child: DayActionTile(
          icon: pending ? Icons.delete_outline : Icons.schedule_send_outlined,
          label: pending ? 'Remove RDW Request' : 'Apply for RDW',
          destructive: pending,
          onTap: onRequest,
        )),
        const SizedBox(width: 6),
        Expanded(child: DayActionTile(
          icon: Icons.add_circle_outline,
          label: 'Allocate Shift – RDW',
          positive: true,
          onTap: onAllocate,
        )),
      ]),
      if (pending) const ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        leading: Icon(Icons.schedule_outlined),
        title: Text('RDW request pending approval'),
      ),
    ],
  );
}

/// Consistent two-column day actions. An unpaired action keeps its half-width
/// tile instead of stretching or squeezing the first row into three columns.
class DayActionGrid extends StatelessWidget {
  const DayActionGrid({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    if (children.length == 1) return children.single;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < children.length; i += 2) ...[
          if (i > 0) const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: children[i]),
              const SizedBox(width: 6),
              Expanded(child: i + 1 < children.length
                  ? children[i + 1] : const SizedBox.shrink()),
            ],
          ),
        ],
      ],
    );
  }
}
