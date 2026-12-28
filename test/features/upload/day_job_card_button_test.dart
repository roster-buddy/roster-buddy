import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roster_buddy/core/models/job_card.dart';
import 'package:roster_buddy/core/services/job_card_service.dart';
import 'package:roster_buddy/features/upload/job_card_viewer.dart';

JobCardMatch _match() => JobCardMatch(
  jobCard: JobCard(
    turnNumber: '214', originalTurnCode: 'WO214', dayCode: 'SX',
    planType: JobCardPlanType.ltp, validFrom: DateTime(2026, 12, 1),
    validTo: DateTime(2026, 12, 31), bookOn: '16:41', bookOff: '00:08',
    rosteredMinutes: 447, rawText: '',
  ),
  documentId: 'card', storagePath: 'card.pdf', originalFilename: 'card.pdf',
);

void main() {
  testWidgets('missing card is automatically disabled', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: DayJobCardButton(
      loadMatch: () async => null,
      openMatch: (_, _) async { fail('Missing card must not open'); },
    ))));
    await tester.pumpAndSettle();
    final button = tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Job Card not available'));
    expect(button.onPressed, isNull);
  });

  testWidgets('job card search is automatic and leaves other actions usable', (tester) async {
    final pending = Completer<JobCardMatch?>();
    var searches = 0;
    var opened = 0;
    var otherAction = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Column(children: [
      DayJobCardButton(
        loadMatch: () { searches++; return pending.future; },
        openMatch: (_, _) async { opened++; },
      ),
      TextButton(onPressed: () => otherAction++, child: const Text('Roster history')),
    ]))));
    await tester.pump();
    expect(searches, 1);
    expect(find.text('Checking Job Card…'), findsOneWidget);
    await tester.tap(find.text('Roster history'));
    expect(otherAction, 1);
    pending.complete(_match());
    await tester.pumpAndSettle();
    expect(opened, 0);
    expect(find.text('Open Job Card (LTP)'), findsOneWidget);
    await tester.tap(find.text('Open Job Card (LTP)'));
    await tester.pumpAndSettle();
    expect(opened, 1);
    expect(searches, 1);
  });

  testWidgets('closing or changing days drops a pending job card result', (tester) async {
    final pending = Completer<JobCardMatch?>();
    var opened = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: DayJobCardButton(
      loadMatch: () => pending.future,
      openMatch: (_, _) async { opened++; },
    ))));
    await tester.pump();
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Text('Next day'))));
    pending.complete(_match());
    await tester.pumpAndSettle();
    expect(opened, 0);
    expect(find.text('Next day'), findsOneWidget);
  });

  testWidgets('a stalled search times out and can be retried', (tester) async {
    final pending = Completer<JobCardMatch?>();
    var searches = 0;
    var opened = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: DayJobCardButton(
      loadMatch: () => ++searches == 1 ? pending.future : Future.value(_match()),
      openMatch: (_, _) async { opened++; },
    ))));
    await tester.pump();
    await tester.pump(const Duration(seconds: 13));
    expect(find.text('Retry Job Card'), findsOneWidget);
    await tester.tap(find.text('Retry Job Card'));
    await tester.pumpAndSettle();
    expect(searches, 2);
    expect(opened, 0);
    await tester.tap(find.text('Open Job Card (LTP)'));
    await tester.pumpAndSettle();
    expect(opened, 1);
    pending.complete(null);
    await tester.pump();
  });
}
