import 'package:flutter/material.dart';

/// Preserve existing duty remarks and keep the explanation in the personal
/// manual time adjustment, rather than changing the shared roster.
class BookOffReason {
  const BookOffReason({required this.previousRemarks, required this.reasons,
    required this.notes});

  static const choices = ['Overtime', 'Delay', 'Report', 'Other'];
  static const _reasonPrefix = 'Book-off reason: ';
  static const _notesPrefix = 'Book-off notes: ';

  final String previousRemarks;
  final Set<String> reasons;
  final String notes;

  factory BookOffReason.fromRemarks(String remarks) {
    final lines = remarks.trim().split('\n');
    final index = lines.lastIndexWhere((line) => line.startsWith(_reasonPrefix));
    if (index < 0) {
      return BookOffReason(previousRemarks: remarks.trim(), reasons: {}, notes: '');
    }
    final selected = lines[index].substring(_reasonPrefix.length).split(', ');
    if (selected.any((reason) => !choices.contains(reason) && reason != 'Not specified')) {
      return BookOffReason(previousRemarks: remarks.trim(), reasons: {}, notes: '');
    }
    final notes = lines.length > index + 1 && lines[index + 1].startsWith(_notesPrefix)
        ? [lines[index + 1].substring(_notesPrefix.length), ...lines.skip(index + 2)].join('\n')
        : '';
    if (lines.length > index + 1 && !lines[index + 1].startsWith(_notesPrefix)) {
      return BookOffReason(previousRemarks: remarks.trim(), reasons: {}, notes: '');
    }
    return BookOffReason(
      previousRemarks: lines.take(index).join('\n').trim(),
      reasons: selected.where(choices.contains).toSet(), notes: notes,
    );
  }

  String get remarks => [
    if (previousRemarks.trim().isNotEmpty) previousRemarks.trim(),
    if (reasons.isNotEmpty || notes.trim().isNotEmpty)
      _reasonPrefix + (reasons.isEmpty ? 'Not specified' : choices.where(reasons.contains).join(', ')),
    if (notes.trim().isNotEmpty) _notesPrefix + notes.trim(),
  ].join('\n');

  static Future<String?> ask(BuildContext context, String remarks) =>
      showDialog<String>(context: context, builder: (_) => _BookOffReasonDialog(
        initial: BookOffReason.fromRemarks(remarks),
      ));
}

class _BookOffReasonDialog extends StatefulWidget {
  const _BookOffReasonDialog({required this.initial});
  final BookOffReason initial;
  @override
  State<_BookOffReasonDialog> createState() => _BookOffReasonDialogState();
}

class _BookOffReasonDialogState extends State<_BookOffReasonDialog> {
  late final Set<String> selected = {...widget.initial.reasons};
  late final TextEditingController notes = TextEditingController(text: widget.initial.notes);

  @override
  void dispose() {
    notes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Reason for book-off change'),
    scrollable: true,
    content: Column(mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Tick any that apply.'),
        for (final reason in BookOffReason.choices)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(reason),
            value: selected.contains(reason),
            onChanged: (checked) => setState(() {
              if (checked == true) {
                selected.add(reason);
              } else {
                selected.remove(reason);
              }
            }),
          ),
        const SizedBox(height: 8),
        TextField(
          controller: notes, minLines: 2, maxLines: 4,
          decoration: const InputDecoration(
            labelText: 'Notes (optional)',
            hintText: 'Add details about the change',
            border: OutlineInputBorder(),
          ),
        ),
      ],
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: () => Navigator.pop(context, BookOffReason(
        previousRemarks: widget.initial.previousRemarks,
        reasons: selected, notes: notes.text,
      ).remarks), child: const Text('Save times')),
    ],
  );
}
