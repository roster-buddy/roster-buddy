import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../core/widgets/roster_decision_sheet.dart';

/// Confirms a personal roster change, not deletion of the underlying sheet.
class RosterHistoryDeleteButton extends StatelessWidget {
  const RosterHistoryDeleteButton({
    required this.isCurrent,
    required this.onConfirmed,
    super.key,
  });

  final bool isCurrent;
  final VoidCallback onConfirmed;

  Future<void> _confirm(BuildContext context) async {
    final confirmed = await showRosterDecisionSheet<bool>(
      context: context,
      builder: (confirmContext) => RosterDecisionSheet(
        title: const Text('Delete this roster entry?'),
        content: Text(
          isCurrent
              ? 'The next available entry will become current. If there isn’t '
                    'another entry, this date will have no duty shown. This '
                    'doesn’t change the published roster or other drivers’ calendars.'
              : 'This removes the entry from your roster history only. It won’t '
                    'change your current entry, the published roster or other '
                    'drivers’ calendars.',
        ),
        actions: [
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.pop(confirmContext, false),
            child: const Text('Cancel'),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(confirmContext, true),
            child: const Text('Delete entry'),
          ),
        ],
      ),
    );
    if (confirmed == true && context.mounted) onConfirmed();
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Delete roster entry',
    icon: const Icon(Icons.delete_outline, color: Color(0xFFB42318)),
    onPressed: () => _confirm(context),
  );
}
