import 'dart:async';

import 'package:drift/native.dart';
import 'package:outbox_sync/outbox_sync.dart';
import 'package:outbox_sync/src/store/database.dart';
import 'package:outbox_sync/src/store/local_store.dart';
import 'package:outbox_sync_protocol/outbox_sync_protocol.dart';
import 'package:test/test.dart';

import 'package:outbox_sync/testing.dart';

import 'support/task.dart';

void main() {
  late MemorySyncServer server;
  late MemoryTransport transport;
  late OutboxSync client;
  late CollectionStore<Task> store;

  setUp(() {
    server = MemorySyncServer();
    transport = MemoryTransport(server);
    client = openClient(transport: transport);
    store = client.collection(tasks);
  });

  tearDown(() => client.close());

  group('local writes', () {
    test('a put is readable at once and waits in the outbox', () async {
      await store.put('a', const Task(title: 'Buy milk'));
      final record = await store.get('a');
      expect(record?.value, const Task(title: 'Buy milk'));
      expect(record?.state, SyncState.pending);
      expect(record?.pendingEdits, 1);
      expect(await client.watchPendingCount().first, 1);
    });

    test('a put that changes nothing queues nothing', () async {
      await store.put('a', const Task(title: 'Buy milk'));
      await store.put('a', const Task(title: 'Buy milk'));
      expect(await client.watchPendingCount().first, 1);
    });

    test(
      'each edit is kept, in order, holding only the fields it changed',
      () async {
        await store.put('a', const Task(title: 'Buy milk'));
        await store.update('a', (t) => t.copyWith(done: true));
        await store.update('a', (t) => t.copyWith(note: 'oat'));
        await client.syncNow();
        final patches = [
          for (final m in transport.pushes.single.mutations) m.patch,
        ];
        expect(patches, [
          {'title': 'Buy milk', 'done': false, 'note': null},
          {'done': true},
          {'note': 'oat'},
        ]);
      },
    );

    test(
      'update of a record that does not exist throws and queues nothing',
      () async {
        await expectLater(store.update('nope', (t) => t), throwsStateError);
        expect(await client.watchPendingCount().first, 0);
      },
    );

    test(
      'a delete hides the record and is queued; deleting again does nothing',
      () async {
        await store.put('a', const Task(title: 'Buy milk'));
        await store.delete('a');
        await store.delete('a');
        expect((await store.get('a'))?.deleted, isTrue);
        expect(await store.watchAll().first, isEmpty);
        expect(await client.watchPendingCount().first, 2);
      },
    );

    test('watchAll emits again when a record changes', () async {
      final seen = <int>[];
      final sub = store.watchAll().listen((list) => seen.add(list.length));
      await store.put('a', const Task(title: 'One'));
      await store.put('b', const Task(title: 'Two'));
      await pumpEventQueue();
      await sub.cancel();
      expect(seen.last, 2);
    });

    test('collection rejects one that open was not given', () {
      final other = SyncCollection<Task>(
        name: 'other',
        fromJson: Task.fromJson,
        toJson: (t) => t.toJson(),
      );
      expect(() => client.collection(other), throwsArgumentError);
    });
  });

  group('push', () {
    test(
      'the first edit of a record names its base version; later ones follow it',
      () async {
        server.write('tasks', 'a', {
          'title': 'Buy milk',
          'done': false,
          'note': null,
        });
        await client.syncNow();
        final base = server.record('tasks', 'a')!.version;

        await store.update('a', (t) => t.copyWith(done: true));
        await store.update('a', (t) => t.copyWith(note: 'oat'));
        await store.put('b', const Task(title: 'New'));
        await client.syncNow();

        final sent = transport.pushes.single.mutations;
        expect(sent[0].baseVersion, base);
        expect(sent[1].follows, sent[0].id);
        expect(sent[2].baseVersion, isNull);
        expect(sent[2].follows, isNull);
      },
    );

    test('applied edits leave the outbox and the record is synced', () async {
      await store.put('a', const Task(title: 'Buy milk'));
      await store.update('a', (t) => t.copyWith(done: true));
      final report = await client.syncNow();
      expect(report.pushed, 2);
      expect((await store.get('a'))?.state, SyncState.synced);
      expect(await client.watchPendingCount().first, 0);
      expect(server.record('tasks', 'a')?.data, {
        'title': 'Buy milk',
        'done': true,
        'note': null,
      });
    });

    test(
      'an edit made mid-push goes in the next round, on the new version',
      () async {
        final slow = _SlowTransport(transport);
        final c = openClient(transport: slow);
        final s = c.collection(tasks);
        await s.put('a', const Task(title: 'One'));
        final sync = c.syncNow();
        await slow.pushStarted;
        await s.update('a', (t) => t.copyWith(done: true));
        slow.release();
        final report = await sync;

        expect(report.pushed, 2);
        expect(report.conflicts, 0);
        expect(slow.pushes.map((p) => p.mutations.length), [1, 1]);
        expect(slow.pushes.last.mutations.single.baseVersion, 1);
        expect((await s.get('a'))?.state, SyncState.synced);
        expect(server.record('tasks', 'a')?.data?['done'], isTrue);
        await c.close();
      },
    );

    test(
      'a result for a mutation that was not sent is a protocol error',
      () async {
        final c = openClient(transport: _WrongIdTransport());
        await c.collection(tasks).put('a', const Task(title: 'One'));
        await expectLater(c.syncNow(), throwsA(isA<ProtocolException>()));
        expect(await c.watchPendingCount().first, 1);
        await c.close();
      },
    );
  });

  group('pull', () {
    test('brings in records from the server and moves the cursor', () async {
      server.write('tasks', 'a', {
        'title': 'From elsewhere',
        'done': false,
        'note': null,
      });
      final report = await client.syncNow();
      expect(report.pulled, 1);
      final record = await store.get('a');
      expect(record?.value?.title, 'From elsewhere');
      expect(record?.state, SyncState.synced);
    });

    test('pages through more changes than one page holds', () async {
      for (var i = 0; i < OutboxSync.pullPageSize + 20; i++) {
        server.write('tasks', 't$i', {
          'title': 'T$i',
          'done': false,
          'note': null,
        });
      }
      final report = await client.syncNow();
      expect(report.pulled, OutboxSync.pullPageSize + 20);
      expect(
        (await store.watchAll().first).length,
        OutboxSync.pullPageSize + 20,
      );
    });

    test('leaves a record with pending edits alone', () async {
      final local = LocalStore(SyncDatabase(NativeDatabase.memory()));
      await local.write('tasks', 'a', (_) => {'title': 'Local'});
      await local.applyPull(
        const PullResponse(
          changes: [
            ServerRecord(
              collection: 'tasks',
              id: 'a',
              version: 3,
              data: {'title': 'Server'},
            ),
          ],
          cursor: 3,
          hasMore: false,
        ),
      );
      final row = await local.row('tasks', 'a');
      expect(row?.data, '{"title":"Local"}');
      expect(row?.serverVersion, isNull);
      expect(await local.cursor(), 3);
      await local.db.close();
    });

    test('a server delete removes the record from view', () async {
      server.write('tasks', 'a', {
        'title': 'Doomed',
        'done': false,
        'note': null,
      });
      await client.syncNow();
      server.write('tasks', 'a', null);
      await client.syncNow();
      expect(await store.watchAll().first, isEmpty);
    });

    test('a cursor older than pruned tombstones triggers a full resync that drops what is gone', () async {
      server.write('tasks', 'keep', {
        'title': 'Keep',
        'done': false,
        'note': null,
      });
      server.write('tasks', 'gone', {
        'title': 'Gone',
        'done': false,
        'note': null,
      });
      await client.syncNow();
      // While this device is away, 'gone' is deleted and its tombstone pruned.
      server.write('tasks', 'gone', null);
      server.write('tasks', 'other', {
        'title': 'Other',
        'done': false,
        'note': null,
      });
      server.pruneTombstones();
      await store.put('mine', const Task(title: 'Unsent'));

      await client.syncNow();

      final ids = [for (final r in await store.watchAll().first) r.id];
      expect(ids, ['keep', 'mine', 'other']);
    });
  });
}

/// Holds the first push until [release] is called.
final class _SlowTransport implements SyncTransport {
  _SlowTransport(this.inner);
  final SyncTransport inner;
  final _started = Completer<void>();
  final _release = Completer<void>();
  Future<void> get pushStarted => _started.future;
  void release() => _release.complete();
  final pushes = <PushRequest>[];

  @override
  Future<PushResponse> push(PushRequest request) async {
    pushes.add(request);
    if (!_started.isCompleted) {
      _started.complete();
      await _release.future;
    }
    return inner.push(request);
  }

  @override
  Future<PullResponse> pull({required int cursor, required int limit}) =>
      inner.pull(cursor: cursor, limit: limit);
}

/// Answers every push with a result for some other mutation.
final class _WrongIdTransport implements SyncTransport {
  @override
  Future<PushResponse> push(PushRequest request) async => PushResponse([
    for (final _ in request.mutations)
      const Applied('someone-else', version: 1),
  ]);

  @override
  Future<PullResponse> pull({required int cursor, required int limit}) async =>
      PullResponse(changes: const [], cursor: cursor, hasMore: false);
}
