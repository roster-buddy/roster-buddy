import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

Future<String?>? openPlatformNoteEditor(BuildContext context, String? note) {
  if (defaultTargetPlatform != TargetPlatform.iOS) return null;
  return showDialog<String>(
    context: context,
    barrierColor: const Color(0x88000000),
    builder: (_) => _IosNoteEditor(note: note),
  );
}

/// Match the note editor used by iPhone Safari without reintroducing that
/// browser's keyboard/shortcut workaround into the installed app.
class _IosNoteEditor extends StatefulWidget {
  const _IosNoteEditor({required this.note});

  final String? note;

  @override
  State<_IosNoteEditor> createState() => _IosNoteEditorState();
}

class _IosNoteEditorState extends State<_IosNoteEditor> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    final note = widget.note ?? '';
    _controller = TextEditingController.fromValue(
      TextEditingValue(
        text: note,
        selection: TextSelection.collapsed(offset: note.length),
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? const Color(0xFFEDF4FC) : const Color(0xFF102A43);
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      backgroundColor: dark ? const Color(0xFF162435) : const Color(0xFFF4F7FA),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      constraints: const BoxConstraints(maxWidth: 420),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.note == null ? 'Add plans or note' : 'Edit plans or note',
              style: TextStyle(
                color: ink,
                fontSize: 22,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 16),
            Text('Personal note', style: TextStyle(color: ink, fontSize: 16)),
            const SizedBox(height: 6),
            TextField(
              controller: _controller,
              autofocus: true,
              minLines: 3,
              maxLines: 3,
              maxLength: 1000,
              textCapitalization: TextCapitalization.sentences,
              style: TextStyle(color: ink, fontSize: 16),
              decoration: InputDecoration(
                hintText: 'For example: Theatre at 19:30',
                counterText: '',
                isDense: true,
                contentPadding: const EdgeInsets.all(10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: ink),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              alignment: WrapAlignment.end,
              children: [
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: ink),
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF1769AA),
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () => Navigator.pop(context, _controller.text),
                  child: const Text('Save'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
