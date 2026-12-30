import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roster_buddy/features/settings/home_release_check.dart';

Widget home({
  required Future<String> Function() check,
  bool online = true,
  bool ready = true,
  Future<void> Function(String)? install,
  VoidCallback? restart,
}) => MaterialApp(home: Scaffold(body: Column(children: [
  const Text('Home'),
  HomeReleaseCheck(
    current: '499.2',
    check: check,
    ready: ready,
    online: online,
    install: install ?? (_) async => fail('Unexpected install'),
    restart: restart ?? () => fail('Unexpected restart'),
  ),
])));

void main() {
  test('compares build and attempt numerically and rejects invalid releases', () {
    expect(newerRelease('500.1', '499.2'), isTrue);
    expect(newerRelease('499.10', '499.2'), isTrue);
    expect(newerRelease('499.2', '499.10'), isFalse);
    expect(newerRelease('499.2', '499.2'), isFalse);
    expect(newerRelease('99.9', '499.2'), isFalse);
    expect(newerRelease('bad response', '499.2'), isFalse);
    expect(newerRelease('500.1', 'development'), isFalse);
  });

  testWidgets('checks alongside loading, waits for Home, Later suppresses repeats',
      (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    var checks = 0;
    Future<String> check() async {
      checks++;
      return '500.1';
    }

    await tester.pumpWidget(home(check: check, ready: false));
    await tester.pumpAndSettle();
    expect(checks, 1);
    expect(find.text('Home'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);

    await tester.pumpWidget(home(check: check));
    await tester.pumpAndSettle();
    expect(find.text('Update available'), findsOneWidget);
    expect(find.textContaining('500.1'), findsOneWidget);
    expect(find.textContaining('499.2'), findsOneWidget);
    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(home(check: check, ready: false));
    await tester.pumpWidget(home(check: check));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(checks, 1);
  });

  testWidgets('offline launch, reconnect and current release are quiet', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    var checks = 0;
    Future<String> check() async {
      checks++;
      return '499.2';
    }

    await tester.pumpWidget(home(check: check, online: false));
    await tester.pumpAndSettle();
    expect(checks, 0);
    await tester.pumpWidget(home(check: check));
    await tester.pumpAndSettle();
    expect(checks, 1);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('check failure is silent and a resume can find a new release',
      (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    var calls = 0;
    await tester.pumpWidget(home(check: () async {
      if (++calls == 1) throw StateError('No connection');
      return '501.1';
    }));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(find.text('Update now'), findsOneWidget);
    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();
  });

  testWidgets('background launch waits for the app to become active', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    var checks = 0;
    await tester.pumpWidget(home(check: () async {
      checks++;
      return '500.1';
    }));
    await tester.pumpAndSettle();
    expect(checks, 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(checks, 1);
    expect(find.text('Update available'), findsOneWidget);
    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();
  });

  testWidgets('a delayed check never covers an open editor', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final result = Completer<String>();
    await tester.pumpWidget(home(check: () => result.future));
    final nav = Navigator.of(tester.element(find.text('Home')));
    unawaited(nav.push<void>(MaterialPageRoute<void>(
      builder: (_) => const Scaffold(body: Text('Editor')),
    )));
    await tester.pumpAndSettle();
    result.complete('501.1');
    await tester.pumpAndSettle();
    expect(find.text('Editor'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    nav.pop();
    await tester.pumpAndSettle();
    expect(find.text('Update available'), findsOneWidget);
    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();
  });

  testWidgets('Update now restarts only after installation succeeds', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final installed = Completer<void>();
    var restarts = 0;
    final versions = <String>[];
    await tester.pumpWidget(home(
      check: () async => '500.1',
      install: (version) {
        versions.add(version);
        return installed.future;
      },
      restart: () => restarts++,
    ));
    await tester.pumpAndSettle();
    expect(versions, isEmpty);
    await tester.tap(find.text('Update now'));
    await tester.pump();
    expect(versions, ['500.1']);
    expect(find.text('Updating Roster Buddy'), findsOneWidget);
    expect(restarts, 0);
    installed.complete();
    await tester.pump();
    expect(restarts, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('installation failure allows retry or Later without a reload',
      (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(home(
      check: () async => '500.1',
      install: (_) async => throw StateError('Connection lost'),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Update now'));
    await tester.pumpAndSettle();
    expect(find.text('Try again'), findsOneWidget);
    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();
    expect(find.text('Home'), findsOneWidget);
  });
}
