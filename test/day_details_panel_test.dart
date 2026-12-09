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

}
