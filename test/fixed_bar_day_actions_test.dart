import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roster_buddy/core/widgets/roster_navigation.dart';

void main() {
  testWidgets('fixed bar leaves a day menu even with an outstanding picker',
      (tester) async {
    final tabs = RosterNavigationController();
    final picker = Completer<void>();
    final selected = <int>[];
    final owner = Object();
    late BuildContext screen;
    await tester.pumpWidget(MaterialApp(
      navigatorObservers: [tabs.observer],
      builder: (_, child) => RosterNavigationHost(controller: tabs, child: child!),
      home: Builder(builder: (context) {
        screen = context;
        return const Scaffold(body: Text('Roster'));
      }),
    ));
    tabs.register(owner, ModalRoute.of(screen)!, 0, (index) async {
      selected.add(index);
      if (index == 2) await picker.future;
    });
    await tester.pumpAndSettle();
    for (final tab in ['Upload', 'Calendar', 'Annual Leave', 'Home', 'Settings']) {
      unawaited(showCupertinoModalPopup<void>(
        context: screen,
        useRootNavigator: false,
        builder: (_) => const CupertinoActionSheet(
          title: Text('More day actions'),
          message: Text('Allocate shift'),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('More day actions'), findsOneWidget);
      await tester.tap(find.text(tab));
      await tester.pumpAndSettle();
      expect(find.text('More day actions'), findsNothing);
    }
    expect(selected, [2, 1, 3, 0, 4]);
    picker.complete();
    await tester.pumpAndSettle();

    unawaited(showDialog<void>(
      context: screen,
      builder: (_) => const PopScope(
        canPop: false, child: AlertDialog(title: Text('Saving')),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Calendar'));
    await tester.pumpAndSettle();
    expect(find.text('Saving'), findsOneWidget);
    expect(selected, hasLength(5));
    await tester.pumpWidget(const SizedBox.shrink());
    tabs.dispose();
  });
}
