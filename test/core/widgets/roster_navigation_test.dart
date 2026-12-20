import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roster_buddy/core/widgets/day_details_panel.dart';
import 'package:roster_buddy/core/widgets/roster_navigation.dart';

void main() {
  testWidgets('one fixed bar on signed-in pages, nested page and day details',
      (tester) async {
    final controller = RosterNavigationController();
    final navKey = GlobalKey<NavigatorState>();
    final selected = <int>[];
    final owner = Object();
    const pages = ['Pay Calculator', 'My Profile', 'Base Roster Setup',
      'Access and subscriptions', 'Depot documents'];
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navKey,
      navigatorObservers: [controller.observer],
      builder: (context, child) =>
          RosterNavigationHost(controller: controller, child: child!),
      home: Builder(builder: (context) {
        final route = ModalRoute.of(context)!;
        Future<void> select(int index) async {
          selected.add(index);
          controller.register(owner, route, index, select);
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          controller.register(owner, route, 0, select);
        });
        return Scaffold(body: Column(children: [
          for (final page in pages)
            TextButton(onPressed: () => Navigator.push<void>(context,
              MaterialPageRoute(builder: (_) => Scaffold(
                appBar: AppBar(title: Text(page)),
                body: Builder(builder: (context) => TextButton(
                  onPressed: () => Navigator.push<void>(context,
                    MaterialPageRoute(builder: (_) => const Scaffold(
                      body: Center(child: Text('Nested page'))))),
                  child: const Text('Open nested page'),
                )),
              ))), child: Text('Open $page')),
          TextButton(onPressed: () => showModalBottomSheet<void>(
            context: context, isScrollControlled: true,
            builder: (_) => const DayDetailsPanel(
              summary: Text('Test shift'), body: [Text('Test details')],
              actions: [Text('More day actions')],
            )), child: const Text('Open day')),
        ]));
      }),
    ));
    await tester.pumpAndSettle();
    final bar = find.byType(NavigationBar);
    expect(bar, findsOneWidget);
    final bottom = tester.getBottomLeft(bar).dy;
    Future<void> open(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(bar, findsOneWidget);
      expect(tester.getBottomLeft(bar).dy, bottom);
    }
    for (final page in pages) {
      await open('Open $page');
      expect(find.text(page), findsOneWidget);
      await open('Open nested page');
      expect(find.text('Nested page'), findsOneWidget);
      await tester.tap(find.text('Calendar'));
      await tester.pumpAndSettle();
      expect(find.text('Nested page'), findsNothing);
      expect(find.text('Open $page'), findsOneWidget);
    }
    await open('Open day');
    final footer = find.text('More day actions');
    expect(footer, findsOneWidget);
    expect(tester.getBottomLeft(footer).dy, lessThan(tester.getTopLeft(bar).dy));
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Day details'), findsNothing);
    expect(selected, [1,1,1,1,1,4]);
    // Logout/removal of the home route must also remove the bar.
    navKey.currentState!.pushAndRemoveUntil<void>(
      MaterialPageRoute(builder: (_) => const Scaffold(body: Text('Signed out'))),
      (_) => false,
    );
    await tester.pumpAndSettle();
    expect(find.text('Signed out'), findsOneWidget);
    expect(bar, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a protected save cannot be dismissed by a navigation tap',
      (tester) async {
    final controller = RosterNavigationController();
    final owner = Object();
    var selections = 0;
    await tester.pumpWidget(MaterialApp(
      navigatorObservers: [controller.observer],
      builder: (context, child) =>
          RosterNavigationHost(controller: controller, child: child!),
      home: Builder(builder: (context) {
        final route = ModalRoute.of(context)!;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          controller.register(owner, route, 0, (_) async { selections++; });
        });
        return Scaffold(body: TextButton(
          child: const Text('Open protected page'),
          onPressed: () => Navigator.push<void>(context, MaterialPageRoute(
            builder: (_) => const PopScope(canPop: false,
              child: Scaffold(body: Text('Saving'))),
          )),
        ));
      }),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open protected page'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Saving'), findsOneWidget);
    expect(selections, 0);
    expect(find.byType(NavigationBar), findsOneWidget);
  });
}
