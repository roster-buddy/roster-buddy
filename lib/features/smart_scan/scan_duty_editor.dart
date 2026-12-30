import 'package:flutter/material.dart';
import '../../core/models/duty.dart';
import '../../core/models/duty_code.dart';
import '../../core/parser/parser_utils.dart';
import '../../core/models/duty_type.dart';
import '../../core/models/roster_source.dart';
import '../../core/formatters/roster_date_format.dart';

class ScanDutyEditor extends StatefulWidget {
  const ScanDutyEditor({
    required this.source,
    this.initial,
    this.date,
    this.payroll,
    this.scannedRow,
    super.key,
  });
  final RosterSource source;
  final Duty? initial;
  final DateTime? date;
  final String? payroll;
  final String? scannedRow;
  @override
  State<ScanDutyEditor> createState() => _ScanDutyEditorState();
}

class _ScanDutyEditorState extends State<ScanDutyEditor> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _date, _pay, _turn, _on, _off;
  late DutyType _type;
  String? _specialCode;
  late bool _amended;
  late final bool _printedAmendment;

  bool get _isRdw => _specialCode == 'RDW';
  @override
  void initState() {
    super.initState();
    final d = widget.initial;
    _printedAmendment = Duty.hasAmendedMarker(d?.rawText ?? widget.scannedRow);
    _amended = _printedAmendment || d?.isAmendedTurn == true;
    _date = TextEditingController(
      text: (d?.date ?? widget.date) == null
          ? ''
          : displayDate((d?.date ?? widget.date)!),
    );
    _pay = TextEditingController(
      text: d?.payrollNumber ?? widget.payroll ?? '',
    );
    _turn = TextEditingController(text: d?.turnNumber ?? '');
    _on = TextEditingController(text: d?.bookOn ?? '');
    _off = TextEditingController(text: d?.bookOff ?? '');
    _type = d?.dutyType ?? DutyType.working;
    _specialCode = switch (d?.amendmentCode?.trim().toUpperCase()) {
      'ND' => 'ND',
      'NDNA' => 'NDNA',
      'RW' || 'RDW' when _type == DutyType.working => 'RDW',
      _ => null,
    };
    if (_specialCode == 'ND') _type = DutyType.restDay;
    if (_specialCode == 'NDNA') _type = DutyType.unavailable;
  }

  @override
  void dispose() {
    for (final c in [_date, _pay, _turn, _on, _off]) {
      c.dispose();
    }
    super.dispose();
  }

  DateTime? _readDate() {
    final m = RegExp(
      r'^(\d{2})/(\d{2})/(\d{4})$',
    ).firstMatch(_date.text.trim());
    if (m == null) return null;
    final d = DateTime(int.parse(m[3]!), int.parse(m[2]!), int.parse(m[1]!));
    return displayDate(d) == _date.text.trim() ? d : null;
  }

  String? _optional(String value) => value.trim().isEmpty ? null : value.trim();

  String? _clock(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return _isRdw ? 'Enter the booked time for RDW' : null;
    if (RegExp(r'^(?:[01]\d|2[0-3]):?[0-5]\d$').hasMatch(text)) return null;
    return 'Use HH:mm or HHmm';
  }

  String? _amendmentCode() {
    if (_specialCode != null) return _specialCode;

    final initial = widget.initial;
    final previous = initial?.amendmentCode;
    final normalised = previous?.trim().toUpperCase();
    // These codes are explicit choices. Changing back to the plain day type
    // must not keep the special status merely because their duty types match.
    final wasSpecial = const {'RDW', 'RW', 'ND', 'NDNA'}.contains(normalised);
    if (!wasSpecial &&
        previous != null &&
        _type == initial?.dutyType &&
        (_type.countsAsWorking ||
            DutyCodeLibrary.dutyTypeFor(previous) == _type)) {
      return previous;
    }
    return _type == DutyType.annualLeave ? 'ALD' : null;
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    final hasShift = _type.countsAsWorking;
    final start = hasShift ? ParserUtils.normaliseTime(_on.text) : null;
    final end = hasShift ? ParserUtils.normaliseTime(_off.text) : null;
    final minutes = start == null || end == null
        ? null
        : ParserUtils.calculateDutyMinutes(start, end);
    Navigator.pop(
      context,
      Duty(
        date: _readDate()!,
        source: widget.source,
        dutyType: _type,
        payrollNumber: _pay.text.trim(),
        driverName: widget.initial?.driverName,
        driverNumber: widget.initial?.driverNumber,
        depot: widget.initial?.depot,
        turnNumber: hasShift ? _optional(_turn.text) : null,
        bookOn: start,
        bookOff: end,
        rosteredMinutes: minutes,
        amendmentCode: _amendmentCode(),
        remarks: [
          if (hasShift && _amended) 'Amended Turn',
          switch (_specialCode) {
            'ND' => 'No shift allocated — available to work',
            'NDNA' => 'No shift allocated — not available to work',
            'RDW' => 'Rest day working (RDW) — checked against the document',
            _ => 'Checked against the document',
          },
        ].join(' · '),
        rawText: widget.initial?.rawText ?? widget.scannedRow,
        pageNumber: widget.initial?.pageNumber,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.initial == null && widget.scannedRow == null
          ? 'Add missing shift'
          : 'Correct record',
    ),
    content: SingleChildScrollView(
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.scannedRow case final String row) Text(row),
            TextFormField(
              controller: _date,
              decoration: const InputDecoration(labelText: 'Date (dd/mm/yyyy)'),
              validator: (_) =>
                  _readDate() == null ? 'Enter a valid date' : null,
            ),
            TextFormField(
              controller: _pay,
              decoration: const InputDecoration(labelText: 'Payroll number'),
              validator: (v) => RegExp(r'^\d{4,8}$').hasMatch(v ?? '')
                  ? null
                  : 'Enter the payroll number',
            ),
            DropdownButtonFormField<String>(
              initialValue: _specialCode ?? _type.name,
              decoration: const InputDecoration(labelText: 'Day type'),
              items:
                  [
                        DutyType.working,
                        DutyType.training,
                        DutyType.medical,
                        DutyType.restDay,
                        DutyType.annualLeave,
                        DutyType.sick,
                        DutyType.publicHoliday,
                        DutyType.unavailable,
                        DutyType.unknown,
                      ]
                      .map(
                        (t) => DropdownMenuItem(
                          value: t.name,
                          child: Text(switch (t) {
                            DutyType.restDay => 'Rest day',
                            DutyType.annualLeave => 'Annual leave',
                            DutyType.publicHoliday => 'Public holiday',
                            _ => t.name,
                          }),
                        ),
                      )
                      .toList()
                      ..addAll(const [
                        DropdownMenuItem(
                          value: 'RDW',
                          child: Text('Rest-day working (RDW)'),
                        ),
                        DropdownMenuItem(value: 'ND', child: Text('ND — available, no shift allocated')),
                        DropdownMenuItem(value: 'NDNA', child: Text('NDNA — unavailable, no shift allocated')),
                      ]),
              validator: (v) =>
                  v == DutyType.unknown.name ? 'Choose a day type' : null,
              onChanged: (v) {
                if (v != null) {
                  setState(() {
                    _specialCode = const {'RDW', 'ND', 'NDNA'}.contains(v)
                        ? v
                        : null;
                    _type = switch (v) {
                      'RDW' => DutyType.working,
                      'ND' => DutyType.restDay,
                      'NDNA' => DutyType.unavailable,
                      _ => DutyType.values.byName(v),
                    };
                  });
                }
              },
            ),
            if (_type.countsAsWorking) ...[
              TextFormField(
                controller: _turn,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(labelText: 'Turn'),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Amended Turn'),
                subtitle: const Text('Use only the matching STP job card'),
                value: _amended,
                onChanged: _printedAmendment
                    ? null
                    : (value) => setState(() => _amended = value ?? false),
              ),
              TextFormField(
                controller: _on,
                keyboardType: TextInputType.datetime,
                decoration: InputDecoration(
                  labelText: _isRdw ? 'Start' : 'Start (optional)',
                ),
                validator: _clock,
              ),
              TextFormField(
                controller: _off,
                keyboardType: TextInputType.datetime,
                decoration: InputDecoration(
                  labelText: _isRdw ? 'End' : 'End (optional)',
                ),
                validator: _clock,
              ),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _save, child: const Text('Use these values')),
    ],
  );
}
