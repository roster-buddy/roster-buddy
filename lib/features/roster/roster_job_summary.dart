import 'package:flutter/material.dart';
import '../../core/models/duty.dart';
import '../../core/models/duty_type.dart';

/// Compact start, finish and turn, shared by roster calendar previews.
class RosterJobSummary extends StatelessWidget {
  const RosterJobSummary({
    required this.duty,
    required this.foreground,
    this.fontSize = 9,
    this.showTurn = true,
    super.key,
  });
  final Duty duty;
  final Color foreground;
  final double fontSize;
  final bool showTurn;

  static bool appliesTo(Duty? duty) =>
      duty != null &&
      duty.dutyType.countsAsWorking &&
      duty.remarks?.contains('awaiting allocation') != true &&
      [duty.bookOn, duty.bookOff, duty.turnNumber]
          .any((value) => value?.trim().isNotEmpty == true);

  String _time(String? value) {
    final text = value?.trim() ?? '';
    return text.isEmpty ? '—' : text.replaceAll(':', '');
  }

  @override
  Widget build(BuildContext context) => SizedBox(width: double.infinity, child: Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      if (duty.specialism case final specialism?)
        Tooltip(
          message: specialism.label,
          child: Icon(
            specialism == DutySpecialism.routeRefresh ? Icons.route : Icons.train,
            size: fontSize + 1,
            color: foreground,
          ),
        ),
      for (final value in [
        _time(duty.bookOn),
        _time(duty.bookOff),
        if (showTurn) duty.displayTurnNumber?.isNotEmpty == true ? duty.displayTurnNumber! : '—',
      ])
        if (value == 'Standby')
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(value, maxLines: 1,
              style: TextStyle(color: foreground, fontSize: fontSize, fontWeight: FontWeight.w800, height: 1.25)),
          )
        else Text(
          value,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: foreground, fontSize: fontSize, fontWeight: FontWeight.w800, height: 1.25),
        ),
    ],
  ));
}
