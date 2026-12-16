import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roster_buddy/features/upload/day_document_links.dart';

void main() {
  testWidgets('day document tile is lazy and can be closed while searching', (tester) async {
    final pending = Completer<List<Map<String, dynamic>>>();
    var loads = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: DayDocumentLinks(
      date: DateTime(2026, 12, 3), tile: true,
      loadDocuments: (_) {
        loads++;
        return pending.future;
      },
    ))));
    await tester.pump();
    expect(loads, 0);
    await tester.tap(find.text('Documents'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(loads, 1);
    expect(find.byTooltip('Close documents'), findsOneWidget);
    await tester.tap(find.byTooltip('Close documents'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byTooltip('Close documents'), findsNothing);
    pending.complete([{'id': 'sheet', 'detected_type': '7_day_amendment',
      'original_filename': 'sheet.pdf'}]);
    await tester.pumpAndSettle();
    expect(find.text('Documents\n(1)'), findsOneWidget);
    await tester.tap(find.text('Documents\n(1)'));
    await tester.pumpAndSettle();
    expect(find.text('sheet.pdf'), findsOneWidget);
    expect(loads, 1);
  });

  for (var day = 14; day <= 21; day++) {
    testWidgets('day documents only show applicable job card packs for Dec $day', (tester) async {
      final date = DateTime(2026, 12, day);
      final expected = date.weekday == DateTime.saturday ? 'sat.pdf'
          : date.weekday == DateTime.sunday ? 'sun.pdf' : 'sx.pdf';
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: DayDocumentLinks(
        date: date, compact: true,
        loadDocuments: (_) async => [
          {'id': 'sx', 'detected_type': 'job_card', 'original_filename': 'sx.pdf'},
          {'id': 'sat', 'detected_type': 'job_card', 'original_filename': 'sat.pdf'},
          {'id': 'sun', 'detected_type': 'job_card', 'original_filename': 'sun.pdf'},
          {'id': 'expired', 'detected_type': 'job_card', 'original_filename': 'expired.pdf'},
          {'id': 'base', 'detected_type': 'base_roster', 'original_filename': 'base.pdf'},
          {'id': 'sheet', 'detected_type': '7_day_amendment', 'original_filename': 'sheet.pdf'},
        ],
        loadActiveBaseDocument: (_) async => 'base',
        loadJobCardDayCodes: (id, requestedDate) async {
          expect(requestedDate, date);
          return switch (id) {
            'sx' => ['SX'], 'sat' => ['SO'], 'sun' => ['SUN'], _ => <String>[],
          };
        },
      ))));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Documents (3)'));
      await tester.pumpAndSettle();
      expect(find.text(expected), findsOneWidget);
      for (final other in ['sx.pdf', 'sat.pdf', 'sun.pdf', 'expired.pdf']) {
        if (other != expected) expect(find.text(other), findsNothing);
      }
      expect(find.text('Base Roster'), findsOneWidget);
      expect(find.text('7-day sheet'), findsOneWidget);
    });
  }

  testWidgets('day popup opens a shared sheet in one tap without another confirmation', (tester) async {
    var opened = 0;
    DateTime? requested;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: DayDocumentLinks(
      date: DateTime(2026, 11, 5),
      loadDocuments: (date) async {
        requested = date;
        return [{'id': 'sheet', 'detected_type': '7_day_amendment', 'original_filename': 'roster.jpg', 'storage_path': 'shared/roster.jpg'}];
      },
      openDocument: (_) async { opened++; },
    ))));
    await tester.pumpAndSettle();
    expect(requested, DateTime(2026, 11, 5));
    expect(find.text('7-day sheet'), findsOneWidget);
    await tester.tap(find.text('7-day sheet'));
    await tester.pumpAndSettle();
    expect(opened, 1);
    expect(find.text('Open document'), findsNothing);
  });
  testWidgets('only the active base roster is shown, amendments remain accessible', (tester) async {
    String? opened;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: DayDocumentLinks(
      date: DateTime(2026, 12, 16), compact: true,
      loadDocuments: (_) async => [
        {'id': 'old', 'detected_type': 'base_roster', 'original_filename': 'old.pdf'},
        {'id': 'new', 'detected_type': 'base_roster', 'original_filename': 'new.pdf'},
        {'id': '7day', 'detected_type': '7_day_amendment', 'original_filename': 'amendment.pdf'},
      ],
      loadActiveBaseDocument: (day) async {
        expect(day, DateTime(2026, 12, 16));
        return 'new';
      },
      openDocument: (row) async { opened = row['id'] as String; },
    ))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Documents (2)'));
    await tester.pumpAndSettle();
    expect(find.text('Base Roster'), findsOneWidget);
    expect(find.text('old.pdf'), findsNothing);
    expect(find.text('new.pdf'), findsOneWidget);
    expect(find.text('7-day sheet'), findsOneWidget);
    await tester.tap(find.text('Base Roster'));
    await tester.pumpAndSettle();
    expect(opened, 'new');
  });
}
