import 'package:flutter/material.dart';

/// Keep the date legible before allocating any remaining width to the badge.
/// Selection controls belong in the body of the tile, not in this row.
class CalendarDayHeader extends StatelessWidget {
  const CalendarDayHeader({
    required this.day,
    required this.foreground,
    this.sourceBadge,
    super.key,
  });

  final int day;
  final Color foreground;
  final Widget? sourceBadge;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Text(
        day.toString(),
        maxLines: 1,
        style: TextStyle(
          color: foreground,
          fontSize: 14,
          fontWeight: FontWeight.w900,
        ),
      ),
      if (sourceBadge != null)
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(left: 2),
            child: Align(
              alignment: Alignment.centerRight,
              child: FittedBox(fit: BoxFit.scaleDown, child: sourceBadge!),
            ),
          ),
        ),
    ],
  );
}
