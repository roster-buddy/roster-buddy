import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

class QueuePositionField extends StatefulWidget {
  const QueuePositionField({
    required this.decoration,
    this.initial = '',
    this.enabled = true,
    this.autofocus = true,
    this.onChanged,
    this.validator,
    this.onSaved,
  });

  final InputDecoration decoration;
  final String initial;
  final bool enabled;
  final bool autofocus;
  final ValueChanged<String>? onChanged;
  final FormFieldValidator<String>? validator;
  final FormFieldSetter<String>? onSaved;

  @override
  State<QueuePositionField> createState() => _QueuePositionFieldState();
}

class _QueuePositionFieldState extends State<QueuePositionField> {
  late final _input = TextEditingController(text: widget.initial)
    ..selection = TextSelection(baseOffset: 0, extentOffset: widget.initial.length);

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _press(String key) {
    final text = _input.text;
    final selection = _input.selection;
    var start = selection.isValid ? selection.start : text.length;
    var end = selection.isValid ? selection.end : text.length;
    if (key == 'Clear') {
      start = 0;
      end = text.length;
    } else if (key == 'Delete' && start == end && start > 0) {
      start--;
    }
    final insert = key.length == 1 ? key : '';
    final next = text.replaceRange(start, end, insert);
    _input.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + insert.length),
    );
    widget.onChanged?.call(next);
  }

  @override
  Widget build(BuildContext context) {
    // On iOS web, focus after a route transition may not raise the keyboard.
    final pad = kIsWeb && Theme.of(context).platform == TargetPlatform.iOS;
    final field = TextFormField(
      controller: _input,
      enabled: widget.enabled,
      autofocus: widget.autofocus,
      keyboardType: pad ? TextInputType.none : TextInputType.number,
      decoration: widget.decoration,
      validator: widget.validator,
      onSaved: widget.onSaved,
      onChanged: widget.onChanged,
    );
    if (!pad) return field;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      field,
      const SizedBox(height: 8),
      for (final row in const [
        ['1', '2', '3'], ['4', '5', '6'], ['7', '8', '9'], ['Clear', '0', 'Delete'],
      ])
        Row(children: [
          for (final key in row)
            Expanded(child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
              child: FilledButton.tonal(
                style: FilledButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(0, 44),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: widget.enabled ? () => _press(key) : null,
                child: key == 'Delete'
                    ? const Icon(Icons.backspace_outlined, semanticLabel: 'Delete')
                    : Text(key, style: TextStyle(fontSize: key == 'Clear' ? 14 : 20)),
              ),
            )),
        ]),
    ]);
  }
}
