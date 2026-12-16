import 'dart:async';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:example/src/demo_app.dart';
import 'package:example/src/device.dart';
import 'package:example/src/task.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:outbox_sync/testing.dart';

void main() {
  late MemorySyncServer server;
  late DemoDevice phone, laptop;

  /// Made inside each test, so the databases live on the test's fake clock.
  void openDevices() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    server = MemorySyncServer();
    phone = DemoDevice(
      name: 'Phone',
      executor: NativeDatabase.memory(),
      transport: server.transport,
    );
    laptop = DemoDevice(
      name: 'Laptop',
      executor: NativeDatabase.memory(),
      transport: server.transport,
    );
  }

  Future<void> show(WidgetTester tester) async {
    openDevices();
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      DemoApp(devices: [phone, laptop], serverLabel: 'memory'),
    );
    await tester.pumpAndSettle();
  }

  /// Runs database and sync work, pumping frames until it finishes. The databases
  /// are in memory and synchronous, so it all runs on the test's fake clock.
  Future<void> act(WidgetTester tester, Future<void> Function() work) async {
    var done = false;
    Object? error;
    StackTrace? stack;
    unawaited(
      work().then<void>(
        (_) => done = true,
        onError: (Object e, StackTrace s) {
          error = e;
          stack = s;
          done = true;
        },
      ),
    );
    for (var i = 0; i < 500 && !done; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    if (!done) fail('the work did not finish');
    if (error case final e?) Error.throwWithStackTrace(e, stack!);
    await tester.pumpAndSettle();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await act(tester, () async {
      await phone.close();
      await laptop.close();
    });
  }

  Finder inPane(String device, Finder finder) => find.descendant(
    of: find
        .ancestor(of: find.text(device), matching: find.byType(Padding))
        .first,
    matching: finder,
  );

  testWidgets('shows both devices, empty and up to date', (tester) async {
    await show(tester);
    expect(find.text('Phone'), findsOneWidget);
    expect(find.text('Laptop'), findsOneWidget);
    expect(find.text('No tasks yet'), findsNWidgets(2));
    expect(find.text('Up to date'), findsNWidgets(2));
    await close(tester);
  });

  testWidgets('a task added on one device is pending, then synced on both', (
    tester,
  ) async {
    await show(tester);
    await tester.enterText(inPane('Phone', find.byType(TextField)), 'Buy milk');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await act(tester, () async {});

    expect(find.text('Buy milk'), findsOneWidget);
    expect(find.text('Pending (1)'), findsOneWidget);
    expect(find.text('1 edit waiting'), findsOneWidget);

    await act(tester, () async {
      await phone.sync.syncNow();
      await laptop.sync.syncNow();
    });
    expect(find.text('Buy milk'), findsNWidgets(2));
    expect(find.text('Synced'), findsNWidgets(2));
    await close(tester);
  });

  testWidgets(
    'the same field edited on both shows a conflict, and "Keep mine" wins it back',
    (tester) async {
      await show(tester);
      await act(tester, () async {
        await phone.store.put(
          't1',
          const Task(title: 'Buy milk', createdAt: 1),
        );
        await phone.sync.syncNow();
        await laptop.sync.syncNow();
        await phone.store.update(
          't1',
          (t) => t.copyWith(title: 'Buy oat milk'),
        );
        await laptop.store.update(
          't1',
          (t) => t.copyWith(title: 'Buy almond milk'),
        );
        await phone.sync.syncNow();
        await laptop.sync.syncNow();
      });
      expect(find.text('Conflict'), findsOneWidget);
      expect(
        find.text('Buy oat milk'),
        findsNWidgets(2),
        reason: 'the server kept the first edit',
      );

      await tester.tap(find.text('Conflict'));
      await tester.pumpAndSettle();
      expect(find.textContaining('title “Buy almond milk”'), findsOneWidget);
      await tester.tap(find.text('Keep mine'));
      await act(tester, () async {
        await laptop.sync.syncNow();
        await phone.sync.syncNow();
      });
      expect(find.text('Buy almond milk'), findsNWidgets(2));
      expect(find.text('Conflict'), findsNothing);
      await close(tester);
    },
  );

  testWidgets('the network switch takes a device offline', (tester) async {
    await show(tester);
    await tester.tap(inPane('Laptop', find.byType(Switch)));
    await tester.pumpAndSettle();
    expect(laptop.online, isFalse);
    await act(tester, () async {
      await laptop.store.put(
        't1',
        const Task(title: 'Offline edit', createdAt: 1),
      );
      try {
        await laptop.sync.syncNow();
        fail('a sync with the network off should fail');
      } on OfflineException {
        // What the switch does.
      }
    });
    expect(find.text('1 edit waiting'), findsOneWidget);
    expect(server.record('tasks', 't1'), isNull);
    await close(tester);
  });
}
