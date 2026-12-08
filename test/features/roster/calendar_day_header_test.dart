import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roster_buddy/features/roster/calendar_day_header.dart';

void main() {
  testWidgets('two-digit dates remain fully visible in narrow selection tiles', (tester) async {
    for (final day in [1, 13, 14, 17, 22, 23, 24, 25, 26, 31]) {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(
        child: SizedBox(
          width: 36,
          height: 72,
          child: Column(children: [
            CalendarDayHeader(
              day: day, foreground: Colors.black,
              sourceBadge: const Text('BASE', style: TextStyle(fontSize: 7)),
            ),
            Expanded(child: Center(child: FittedBox(
              fit: BoxFit.scaleDown,
              child: SizedBox(width: 22, height: 22,
                child: Checkbox(value: true, onChanged: (_) {})),
            ))),
            const Text('Rest', style: TextStyle(fontSize: 9)),
          ]),
        ),
      ))));
      final text = find.text('$day');
      expect(text, findsOneWidget);
      final painter = TextPainter(
        text: TextSpan(text: '$day', style: tester.widget<Text>(text).style),
        textDirection: TextDirection.ltr,
      )..layout();
      expect(tester.getSize(text).width, greaterThanOrEqualTo(painter.width - 0.01));
      expect(tester.getRect(text).overlaps(tester.getRect(find.byType(Checkbox))), isFalse);
      expect(tester.takeException(), isNull);
      painter.dispose();
    }
  });
}
