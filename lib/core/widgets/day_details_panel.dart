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
