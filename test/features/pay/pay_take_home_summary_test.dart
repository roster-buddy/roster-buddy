import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roster_buddy/features/pay/pay_page.dart';
import 'package:roster_buddy/features/pay/roster_pay.dart';

void main() {
  test('Home shows adjusted payday without brackets and rolls over the next day', () {
    expect(homePaydayLabel(PayPeriod.shownOnHome(DateTime(2026, 12, 16))),
      'Next Pay Day 31 December');
    expect(homePaydayLabel(PayPeriod.shownOnHome(DateTime(2026, 12, 31, 23, 59))),
      'Next Pay Day 31 December');
    expect(homePaydayLabel(PayPeriod.shownOnHome(DateTime(2027, 1, 1))),
      'Next Pay Day 29 January');
  });

  testWidgets('projected take-home is above and larger than take-home to date', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(
      body: PayTakeHomeSummary(projected: 4160.77, toDate: 3405.78),
    )));
    final projected = find.text('£4,160.77');
    final toDate = find.text('£3,405.78');
    expect(find.text('Projected take-home'), findsOneWidget);
    expect(find.text('Take-home pay to date'), findsOneWidget);
    expect(projected, findsOneWidget);
    expect(toDate, findsOneWidget);
    expect(tester.getTopLeft(projected).dy, lessThan(tester.getTopLeft(toDate).dy));
    expect(tester.widget<Text>(projected).style!.fontSize!,
      greaterThan(tester.widget<Text>(toDate).style!.fontSize!));
  });

  testWidgets('unsupported tax settings are not displayed as zero take-home', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(
      body: PayTakeHomeSummary(projected: null, toDate: null),
    )));
    expect(find.text('Unavailable for this tax code or year'), findsOneWidget);
    expect(find.text('Unavailable'), findsOneWidget);
    expect(find.text('£0.00'), findsNothing);
  });
}
