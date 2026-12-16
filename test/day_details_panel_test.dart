import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roster_buddy/core/widgets/day_details_panel.dart';

void main() {
  testWidgets('first keyboard opening keeps shift and Save above keyboard',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    var saved = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      body: Builder(builder: (context) => TextButton(
        onPressed: () => showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          enableDrag: false,
          builder: (_) => DayDetailsPanel(
            summary: SizedBox(height: 230, child: Column(children: [
              const TextField(key: Key('time')),
              TextButton(onPressed: () { saved++; }, child: const Text('Save')),
            ])),
            body: List.generate(12, (i) => Text('Document $i')),
            actions: const [Text('Request annual leave')],
          ),
        ),
        child: const Text('Open day'),
      )),
    )));
    await tester.tap(find.text('Open day'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('time')));
    tester.view.viewInsets = const FakeViewPadding(bottom: 340);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getBottomRight(find.text('Save')).dy, lessThan(504));
    expect(find.text('Request annual leave'), findsNothing);
    await tester.tap(find.text('Save'));
    expect(saved, 1);
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    expect(find.text('Request annual leave'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('compact day tiles retain full labels on narrow screens', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(
      child: MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
        child: SizedBox(width: 270, child: Row(children: [
          Expanded(child: DayActionTile(icon: Icons.history, label: 'Roster History', onTap: () {})),
          const SizedBox(width: 6),
          Expanded(child: DayActionTile(icon: Icons.description_outlined, label: 'Documents (4)', onTap: () {})),
          const SizedBox(width: 6),
          Expanded(child: DayActionTile(icon: Icons.flight_takeoff, label: 'Request Annual Leave', destructive: true, onTap: () {})),
        ])),
      ),
    ))));
    for (final label in ['Roster\nHistory', 'Documents\n(4)', 'Request\nAnnual Leave']) {
      final finder = find.text(label);
      expect(finder, findsOneWidget);
      expect(tester.widget<Text>(finder).overflow, isNot(TextOverflow.ellipsis));
      expect(find.ancestor(of: finder, matching: find.byType(FittedBox)), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('rest day actions are matching tiles and preserve pending state', (tester) async {
    var requests = 0, allocations = 0;
    Future<void> show(bool pending) => tester.pumpWidget(MaterialApp(home: Scaffold(
      body: Center(child: SizedBox(width: 340, child: RestDayActionTiles(
        pending: pending, onRequest: () { requests++; },
        onAllocate: () { allocations++; },
      ))),
    )));
    await show(true);
    final remove = find.text('Remove RDW\nRequest');
    final allocate = find.text('Allocate Shift\n– RDW');
    expect(remove, findsOneWidget);
    expect(allocate, findsOneWidget);
    final tiles = find.byType(DayActionTile);
    expect(tiles, findsNWidgets(2));
    expect(tester.getSize(tiles.first), tester.getSize(tiles.last));
    final removeMaterial = tester.widget<Material>(find.descendant(of: tiles.first, matching: find.byType(Material)).first);
    final allocateMaterial = tester.widget<Material>(find.descendant(of: tiles.last, matching: find.byType(Material)).first);
    expect(removeMaterial.color, const Color(0xFFD34242));
    expect(allocateMaterial.color, const Color(0xFF2E7D32));
    expect(tester.widget<Text>(remove).style?.color, Colors.white);
    expect(tester.widget<Text>(allocate).style?.color, Colors.white);
    await tester.tap(remove);
    await tester.tap(allocate);
    expect(requests, 1);
    expect(allocations, 1);
    expect(find.text('RDW request pending approval'), findsOneWidget);
    await show(false);
    expect(find.text('Apply for\nRDW'), findsOneWidget);
    expect(tester.widget<DayActionTile>(tiles.first).destructive, isFalse);
    expect(tester.widget<DayActionTile>(tiles.last).positive, isTrue);
    expect(find.text('RDW request pending approval'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('working day actions use two equal columns and leave the third tile on row two', (tester) async {
    var requested = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(
      child: SizedBox(width: 340, child: DayActionGrid(children: [
        DayActionTile(icon: Icons.history, label: 'Roster History', onTap: () {}),
        DayActionTile(icon: Icons.description_outlined, label: 'Documents (3)', onTap: () {}),
        DayActionTile(icon: Icons.flight_takeoff, label: 'Request Annual Leave',
          destructive: true, onTap: () { requested++; }),
      ])),
    ))));
    final tiles = find.byType(DayActionTile);
    expect(tiles, findsNWidgets(3));
    final first = tester.getRect(tiles.at(0));
    final second = tester.getRect(tiles.at(1));
    final third = tester.getRect(tiles.at(2));
    expect(first.size, second.size);
    expect(first.size, third.size);
    expect(first.top, second.top);
    expect(first.left, third.left);
    expect(third.top, first.bottom + 6);
    await tester.tap(tiles.at(2));
    expect(requested, 1);
    expect(tester.takeException(), isNull);
  });


  testWidgets('day arrows navigate in the same sheet and reset date-specific content',
      (tester) async {
    final requested = <DateTime>[];
    final pending = <Completer<String>>[];
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      body: Builder(builder: (context) => TextButton(
        onPressed: () => showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          builder: (_) => DayDetailsNavigator<String>(
            initialDate: DateTime(2026, 12, 31),
            initialData: 'Turn 213',
            loadDay: (date) {
              requested.add(date);
              final result = Completer<String>();
              pending.add(result);
              return result.future;
            },
            builder: (_, date, data, previous, next, _) => DayDetailsPanel(
              summary: DayNavigationHeader(date: date, onPrevious: previous, onNext: next),
              body: [Text(data), const TextField()],
              actions: [Text('Actions for ${date.day}')],
            ),
          ),
        ),
        child: const Text('Open day'),
      )),
    )));
    await tester.tap(find.text('Open day'));
    await tester.pumpAndSettle();
    expect(find.text('Thursday 31 December 2026'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'old note');
    await tester.tap(find.byTooltip('Next day'));
    await tester.pump();
    expect(requested.single, DateTime(2027, 1, 1));
    expect(find.text('Turn 213'), findsNothing);
    expect(find.text('Actions for 31'), findsNothing);
    expect(find.text('Friday 1 January 2027'), findsOneWidget);
    pending.single.complete('Rest day');
    await tester.pumpAndSettle();
    expect(find.text('Rest day'), findsOneWidget);
    expect(find.text('old note'), findsNothing);
    expect(find.text('Actions for 1'), findsOneWidget);
    expect(find.byTooltip('Close day details'), findsOneWidget);
    await tester.tap(find.byTooltip('Previous day'));
    await tester.pump();
    expect(requested.last, DateTime(2026, 12, 31));
    pending.last.complete('Turn 214');
    await tester.pumpAndSettle();
    expect(find.text('Turn 214'), findsOneWidget);
    expect(find.text('Rest day'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed day navigation can retry without showing the wrong duty',
      (tester) async {
    var attempts = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      body: DayDetailsNavigator<String>(
        initialDate: DateTime(2026, 12, 16),
        initialData: 'Old duty',
        loadDay: (_) async {
          if (++attempts == 1) throw StateError('Offline');
          return 'New duty';
        },
        builder: (_, date, data, previous, next, _) => DayDetailsPanel(
          summary: DayNavigationHeader(date: date, onPrevious: previous, onNext: next),
          body: [Text(data)],
          actions: const [],
        ),
      ),
    )));
    await tester.tap(find.byTooltip('Next day'));
    await tester.pumpAndSettle();
    expect(find.text('Could not load this day. Please try again.'), findsOneWidget);
    expect(find.text('Old duty'), findsNothing);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.text('New duty'), findsOneWidget);
    expect(find.text('Thursday 17 December 2026'), findsOneWidget);
  });


  testWidgets('horizontal swipes navigate dates, but vertical drags and editing do not',
      (tester) async {
    final requested = <DateTime>[];
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      body: DayDetailsNavigator<String>(
        initialDate: DateTime(2026, 12, 31),
        initialData: 'Turn 213',
        loadDay: (date) async {
          requested.add(date);
          return 'Duty ${date.day}';
        },
        builder: (_, date, data, previous, next, setNavigationEnabled) => DayDetailsPanel(
          summary: DayNavigationHeader(date: date, onPrevious: previous, onNext: next),
          body: [
            Text(data),
            TextButton(onPressed: () => setNavigationEnabled(false),
                child: const Text('Begin editing')),
            TextButton(onPressed: () => setNavigationEnabled(true),
                child: const Text('Finish editing')),
            for (int i = 0; i < 20; i++) Text('Detail row $i'),
          ],
          actions: const [],
        ),
      ),
    )));
    await tester.drag(find.text('Thursday 31 December 2026'), const Offset(-150, 0));
    await tester.pumpAndSettle();
    expect(requested, [DateTime(2027, 1, 1)]);
    expect(find.text('Friday 1 January 2027'), findsOneWidget);
    await tester.drag(find.text('Friday 1 January 2027'), const Offset(150, 0));
    await tester.pumpAndSettle();
    expect(requested.last, DateTime(2026, 12, 31));
    expect(requested.length, 2);

    await tester.tap(find.text('Begin editing'));
    await tester.pumpAndSettle();
    await tester.drag(find.text('Thursday 31 December 2026'), const Offset(-150, 0));
    await tester.pumpAndSettle();
    expect(requested.length, 2);
    await tester.tap(find.text('Finish editing'));
    await tester.pumpAndSettle();
    await tester.drag(find.text('Duty 31'), const Offset(0, -150));
    await tester.pumpAndSettle();
    expect(requested.length, 2);
    await tester.drag(find.text('Thursday 31 December 2026'), const Offset(-150, 0));
    await tester.pumpAndSettle();
    expect(requested.last, DateTime(2027, 1, 1));
    expect(requested.length, 3);
  });

}
