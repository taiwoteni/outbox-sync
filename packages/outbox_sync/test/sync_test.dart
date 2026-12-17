import 'package:outbox_sync/outbox_sync.dart';
import 'package:outbox_sync_protocol/outbox_sync_protocol.dart';
import 'package:test/test.dart';

import 'package:outbox_sync/testing.dart';

import 'support/task.dart';

/// Two devices against one server, for each strategy.
void main() {
  late MemorySyncServer server;

  setUp(() => server = MemorySyncServer());

  Future<(OutboxSync, CollectionStore<Task>)> device(
    ConflictStrategy strategy,
  ) async {
    final collection = tasksWith(strategy);
    final client = openClient(
      transport: MemoryTransport(server),
      collection: collection,
    );
    addTearDown(client.close);
    return (client, client.collection(collection));
  }

  test('an edit on one device reaches the other', () async {
    final (phone, phoneTasks) = await device(ConflictStrategy.fieldMerge);
    final (laptop, laptopTasks) = await device(ConflictStrategy.fieldMerge);
    await phoneTasks.put('a', const Task(title: 'Buy milk'));
    await phone.syncNow();
    await laptop.syncNow();
    expect((await laptopTasks.get('a'))?.value, const Task(title: 'Buy milk'));
    expect((await laptopTasks.get('a'))?.state, SyncState.synced);
  });

  group('fieldMerge', () {
    test('edits to different fields both survive, with no conflict', () async {
      final (phone, phoneTasks) = await device(ConflictStrategy.fieldMerge);
      final (laptop, laptopTasks) = await device(ConflictStrategy.fieldMerge);
      await phoneTasks.put('a', const Task(title: 'Buy milk'));
      await phone.syncNow();
      await laptop.syncNow();

      await phoneTasks.update('a', (t) => t.copyWith(done: true));
      await laptopTasks.update('a', (t) => t.copyWith(note: 'oat'));
      await phone.syncNow();
      final report = await laptop.syncNow();
      await phone.syncNow();

      expect(report.conflicts, 1);
      const both = Task(title: 'Buy milk', done: true, note: 'oat');
      expect((await laptopTasks.get('a'))?.value, both);
      expect((await phoneTasks.get('a'))?.value, both);
      expect((await laptopTasks.get('a'))?.state, SyncState.synced);
    });

    test('the same field edited on both: the server value stays, the local one is kept', () async {
      final (phone, phoneTasks) = await device(ConflictStrategy.fieldMerge);
      final (laptop, laptopTasks) = await device(ConflictStrategy.fieldMerge);
      await phoneTasks.put('a', const Task(title: 'Buy milk'));
      await phone.syncNow();
      await laptop.syncNow();

      await phoneTasks.update('a', (t) => t.copyWith(title: 'Phone title'));
      await laptopTasks.update('a', (t) => t.copyWith(title: 'Laptop title'));
      await phone.syncNow();
      await laptop.syncNow();

      final record = await laptopTasks.get('a');
      expect(record?.value?.title, 'Phone title');
      expect(record?.state, SyncState.conflicted);
      expect(record?.conflict?.values, {'title': 'Laptop title'});
      expect(await laptopTasks.watchConflicts().first, hasLength(1));

      await laptopTasks.restoreConflict('a');
      await laptop.syncNow();
      await phone.syncNow();
      expect((await phoneTasks.get('a'))?.value?.title, 'Laptop title');
      expect((await laptopTasks.get('a'))?.state, SyncState.synced);
    });

    test(
      'several queued edits to a conflicted record are rebased as one',
      () async {
        final (phone, phoneTasks) = await device(ConflictStrategy.fieldMerge);
        final (laptop, laptopTasks) = await device(ConflictStrategy.fieldMerge);
        await phoneTasks.put('a', const Task(title: 'Buy milk'));
        await phone.syncNow();
        await laptop.syncNow();

        await phoneTasks.update('a', (t) => t.copyWith(title: 'Buy oat milk'));
        await laptopTasks.update('a', (t) => t.copyWith(done: true));
        await laptopTasks.update('a', (t) => t.copyWith(note: 'two cartons'));
        await phone.syncNow();
        await laptop.syncNow();
        await phone.syncNow();

        const merged = Task(
          title: 'Buy oat milk',
          done: true,
          note: 'two cartons',
        );
        expect((await phoneTasks.get('a'))?.value, merged);
        expect(server.record('tasks', 'a')?.data, merged.toJson());
      },
    );
  });

  group('lastWriteWins', () {
    test('the last device to reach the server sets the whole record', () async {
      final (phone, phoneTasks) = await device(ConflictStrategy.lastWriteWins);
      final (laptop, laptopTasks) = await device(
        ConflictStrategy.lastWriteWins,
      );
      await phoneTasks.put('a', const Task(title: 'Buy milk'));
      await phone.syncNow();
      await laptop.syncNow();

      await phoneTasks.update('a', (t) => t.copyWith(done: true));
      await laptopTasks.update('a', (t) => t.copyWith(title: 'Laptop title'));
      await phone.syncNow();
      await laptop.syncNow();
      await phone.syncNow();

      const laptopRecord = Task(title: 'Laptop title');
      expect((await phoneTasks.get('a'))?.value, laptopRecord);
      expect((await laptopTasks.get('a'))?.state, SyncState.synced);
    });
  });

  for (final strategy in ConflictStrategy.values) {
    group('${strategy.name}, deletes', () {
      test('a delete on one device beats an edit on the other', () async {
        final (phone, phoneTasks) = await device(strategy);
        final (laptop, laptopTasks) = await device(strategy);
        await phoneTasks.put('a', const Task(title: 'Buy milk'));
        await phone.syncNow();
        await laptop.syncNow();

        await phoneTasks.delete('a');
        await laptopTasks.update('a', (t) => t.copyWith(done: true));
        await phone.syncNow();
        await laptop.syncNow();

        final record = await laptopTasks.get('a');
        expect(record?.deleted, isTrue);
        expect(record?.conflict?.deletedRemotely, isTrue);
        expect(await laptopTasks.watchAll().first, isEmpty);
        expect(server.record('tasks', 'a')?.deleted, isTrue);
      });

      test(
        'a local delete that meets a remote edit is sent again and wins',
        () async {
          final (phone, phoneTasks) = await device(strategy);
          final (laptop, laptopTasks) = await device(strategy);
          await phoneTasks.put('a', const Task(title: 'Buy milk'));
          await phone.syncNow();
          await laptop.syncNow();

          await phoneTasks.update('a', (t) => t.copyWith(done: true));
          await laptopTasks.delete('a');
          await phone.syncNow();
          await laptop.syncNow();
          await phone.syncNow();

          expect(server.record('tasks', 'a')?.deleted, isTrue);
          expect(await phoneTasks.watchAll().first, isEmpty);
        },
      );
    });
  }

  test(
    'a push whose answer was lost is applied once when sent again',
    () async {
      final lossy = _LoseFirstAnswer(MemoryTransport(server));
      final client = openClient(transport: lossy);
      addTearDown(client.close);
      final store = client.collection(tasks);
      await store.put('a', const Task(title: 'Buy milk'));
      await store.update('a', (t) => t.copyWith(done: true));

      await expectLater(client.syncNow(), throwsA(isA<StateError>()));
      expect(await client.watchPendingCount().first, 2);

      final report = await client.syncNow();
      expect(report.pushed, 2);
      expect(report.conflicts, 0);
      expect(server.record('tasks', 'a')?.version, 2);
      expect((await store.get('a'))?.state, SyncState.synced);
    },
  );

  group('after the retention window', () {
    test(
      'an edit resent once its id is forgotten conflicts, and changes nothing',
      () async {
        final store = openClient(
          transport: _LoseFirstAnswer(MemoryTransport(server)),
        );
        addTearDown(store.close);
        final tasks = store.collection(tasksWith(ConflictStrategy.fieldMerge));
        await tasks.put('a', const Task(title: 'Buy milk'));

        // Applied, but the answer is lost. The id is pruned before the retry.
        await expectLater(store.syncNow(), throwsA(isA<StateError>()));
        server.forgetMutationIds();
        final report = await store.syncNow();

        expect(report.conflicts, 1);
        expect(await store.watchPendingCount().first, 0);
        expect(server.record('tasks', 'a')?.version, 1);
        final record = await tasks.get('a');
        expect(record?.value, const Task(title: 'Buy milk'));
        expect(record?.state, SyncState.synced);
      },
    );

    test(
      'restoring a record whose tombstone was pruned shows the conflict again',
      () async {
        final (phone, phoneTasks) = await device(ConflictStrategy.fieldMerge);
        final (laptop, laptopTasks) = await device(ConflictStrategy.fieldMerge);
        await phoneTasks.put('a', const Task(title: 'Buy milk'));
        await phone.syncNow();
        await laptop.syncNow();
        await phoneTasks.delete('a');
        await laptopTasks.update('a', (t) => t.copyWith(done: true));
        await phone.syncNow();
        await laptop.syncNow();
        expect((await laptopTasks.get('a'))?.conflict?.deletedRemotely, isTrue);

        server.pruneTombstones();
        await laptopTasks.restoreConflict('a');
        await laptop.syncNow();

        final record = await laptopTasks.get('a');
        expect(record?.deleted, isTrue);
        expect(record?.conflict?.deletedRemotely, isTrue);
        expect(server.record('tasks', 'a'), isNull);
      },
    );
  });
}

/// Delivers the first push to the server, then fails as if the answer was lost.
final class _LoseFirstAnswer implements SyncTransport {
  _LoseFirstAnswer(this.inner);
  final SyncTransport inner;
  var _lost = false;

  @override
  Future<PushResponse> push(PushRequest request) async {
    final response = await inner.push(request);
    if (_lost) return response;
    _lost = true;
    throw StateError('connection reset');
  }

  @override
  Future<PullResponse> pull({required int cursor, required int limit}) =>
      inner.pull(cursor: cursor, limit: limit);
}
