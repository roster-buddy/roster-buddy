import 'package:flutter/material.dart';
import '../../core/formatters/roster_date_format.dart';

enum TimesheetReviewGroup { action, awaiting, resolved }

/// In notification mode pendingLocal contains only explicit manager follow-ups.
bool showTimesheetReview({required bool actionsOnly, required int discrepancies,
  required int awaiting, required int pendingLocal, required bool hasError}) =>
    !actionsOnly || discrepancies > 0 || awaiting > 0 || pendingLocal > 0 || hasError;

TimesheetReviewGroup timesheetReviewGroup(String? status, {
  required bool discrepancy, required bool rosterChecked,
}) {
  if (!rosterChecked) return TimesheetReviewGroup.awaiting;
  if (discrepancy) return TimesheetReviewGroup.action;
  if (status == 'Matches Roster Buddy' ||
      status == 'Confirmed against recorded overtime' ||
      status == 'Updated immediately — matches timesheet' ||
      status == 'Previously checked against original — matches confirmed payroll') {
    return TimesheetReviewGroup.resolved;
  }
  return TimesheetReviewGroup.awaiting;
}

Color _groupColor(BuildContext context, TimesheetReviewGroup group) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return switch (group) {
    TimesheetReviewGroup.action => Theme.of(context).colorScheme.error,
    TimesheetReviewGroup.awaiting => dark ? Colors.amber.shade300 : Colors.orange.shade900,
    TimesheetReviewGroup.resolved => dark ? Colors.green.shade300 : Colors.green.shade800,
  };
}

IconData _groupIcon(TimesheetReviewGroup group) => switch (group) {
  TimesheetReviewGroup.action => Icons.error_outline,
  TimesheetReviewGroup.awaiting => Icons.schedule,
  TimesheetReviewGroup.resolved => Icons.check_circle,
};

class TimesheetReviewSection extends StatelessWidget {
  const TimesheetReviewSection({super.key, required this.group, required this.title,
    required this.count, required this.children, required this.emptyMessage,
    this.initiallyExpanded = false});
  final TimesheetReviewGroup group;
  final String title, emptyMessage;
  final int count;
  final List<Widget> children;
  final bool initiallyExpanded;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.symmetric(vertical: 4),
    child: ExpansionTile(
      initiallyExpanded: initiallyExpanded,
      maintainState: true,
      tilePadding: const EdgeInsets.symmetric(horizontal: 12),
      leading: Icon(_groupIcon(group), color: _groupColor(context, group)),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text('$count ${count == 1 ? 'entry' : 'entries'}'),
      childrenPadding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      children: count == 0 ? [Padding(padding: const EdgeInsets.all(8), child: Text(emptyMessage))] : children,
    ),
  );
}

class TimesheetReviewCard extends StatelessWidget {
  const TimesheetReviewCard({super.key, required this.date, required this.status,
    required this.group, required this.comparisons, required this.details,
    this.updateLabel, this.onUpdate, this.updating = false});
  final DateTime date;
  final String status;
  final TimesheetReviewGroup group;
  final List<({String label, String value})> comparisons;
  final List<Widget> details;
  final String? updateLabel;
  final VoidCallback? onUpdate;
  final bool updating;

  @override
  Widget build(BuildContext context) {
    final color = _groupColor(context, group);
    const weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    final theme = Theme.of(context);
    final dateLabel = '${weekdays[date.weekday - 1]} ${displayDate(date)}';
    final shape = RoundedRectangleBorder(
      side: BorderSide(color: color.withValues(alpha: 0.65)),
      borderRadius: BorderRadius.circular(12),
    );
    if (group == TimesheetReviewGroup.resolved && updateLabel == null && !updating) {
      // A matched day needs only its date and outcome until expanded.
      return Card(
        margin: const EdgeInsets.symmetric(vertical: 4),
        elevation: 0,
        shape: shape,
        child: ExpansionTile(
          dense: true,
          tilePadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
          leading: Icon(_groupIcon(group), color: color, size: 22),
          title: Text(dateLabel, style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text(status, style: TextStyle(color: color, fontWeight: FontWeight.w600)),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          children: details,
        ),
      );
    }
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      elevation: 0,
      shape: shape,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(_groupIcon(group), color: color, size: 22),
            const SizedBox(width: 8),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(dateLabel, style: const TextStyle(fontWeight: FontWeight.w800)),
              Text(status, style: TextStyle(color: color, fontWeight: FontWeight.w600)),
            ])),
          ]),
          if (comparisons.isNotEmpty) ...[
            const SizedBox(height: 8),
            for (final comparison in comparisons)
              if (comparison.value.isEmpty)
                Padding(padding: const EdgeInsets.only(top: 6, bottom: 2),
                  child: Text(comparison.label, style: theme.textTheme.labelMedium))
              else
                Padding(padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(flex: 4, child: Text(comparison.label,
                        style: TextStyle(color: theme.colorScheme.onSurfaceVariant))),
                    const SizedBox(width: 8),
                    Expanded(flex: 6, child: Text(comparison.value,
                        textAlign: TextAlign.end,
                        style: const TextStyle(fontWeight: FontWeight.w600))),
                  ])),
          ],
          if (updateLabel != null || updating)
            CheckboxListTile(
              dense: true, contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: false,
              title: Text(updating ? 'Updating…' : updateLabel!),
              onChanged: updating || onUpdate == null ? null :
                  (checked) { if (checked == true) onUpdate!(); },
            ),
          if (details.isNotEmpty) ...[
            const SizedBox(height: 8),
            const Divider(),
            ...details,
          ],
        ]),
      ),
    );
  }
}
