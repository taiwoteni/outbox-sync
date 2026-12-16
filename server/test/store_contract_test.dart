import 'dart:async';
import 'dart:io';

import 'package:outbox_sync_protocol/outbox_sync_protocol.dart';
import 'package:outbox_sync_server/server.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

/// The same rules, checked against each store.
void main() {
  group('MemorySyncStore', () {
    late MemorySyncStore store;
    contract(
      () async => store = MemorySyncStore(),
      pruneAll: () async {
        final last = (await store.pull(cursor: 0, limit: 100000)).cursor;
        store.pruneTombstones(through: last);
      },
    );
  });

  final url = Platform.environment['TEST_DATABASE_URL'];
  group(
    'PostgresSyncStore',
    skip: url == null ? 'set TEST_DATABASE_URL to run' : false,
    () {
      late PostgresSyncStore store;
      contract(() async {
        await _resetDatabase(url!);
        store = await PostgresSyncStore.open(url);
        addTearDown(store.close);
        return store;
      }, pruneAll: () => store.prune(Duration.zero));

      test('concurrent pushes never let a pull skip a version', () async {
        await _resetDatabase(url!);
        final store = await PostgresSyncStore.open(url);
        addTearDown(store.close);

        final seen = <int>{};
        var cursor = 0, writing = true;
        final reader = () async {
          while (writing) {
            final page = await store.pull(cursor: cursor, limit: 50);
            seen.addAll(page.changes.map((c) => c.version));
            cursor = page.cursor;
          }
        }();
        // Eight writers each push ten batches of twenty records, so their
        // transactions overlap while the reader keeps pulling.
        await Future.wait([
          for (var w = 0; w < 8; w++)
            () async {
              for (var b = 0; b < 10; b++) {
                await store.push(
                  PushRequest([
                    for (var i = 0; i < 20; i++)
                      _put('w$w-$b-$i', {'n': i}, record: 'w$w-$b-$i'),
                  ]),
                );
              }
            }(),
        ]);
        writing = false;
        await reader;
        // Drain what the reader hadn't reached; it must not have jumped past anything.
        while (true) {
          final page = await store.pull(cursor: cursor, limit: 50);
          seen.addAll(page.changes.map((c) => c.version));
          cursor = page.cursor;
          if (!page.hasMore) break;
        }
        expect(seen, hasLength(1600));
        expect(seen, containsAll(List.generate(1600, (i) => i + 1)));
      });

      test('the same mutation pushed twice at once is applied once', () async {
        await _resetDatabase(url!);
        final store = await PostgresSyncStore.open(url);
        addTearDown(store.close);
        final request = PushRequest([
          _put('same', {'n': 1}),
        ]);
        final results = await Future.wait([
          store.push(request),
          store.push(request),
        ]);
        final statuses = results
            .map((r) => r.results.single.runtimeType)
            .toSet();
        expect(statuses, {Applied, Duplicate});
      });

      test('open is safe to run again on an existing schema', () async {
        final again = await PostgresSyncStore.open(url!);
        await again.close();
      });
    },
  );
}

Mutation _put(
  String id,
  JsonMap patch, {
  int? base,
  String? follows,
  String record = 'a',
}) => Mutation(
  id: id,
  collection: 'tasks',
  recordId: record,
  kind: MutationKind.put,
  patch: patch,
  baseVersion: base,
  follows: follows,
);

Mutation _delete(String id, {int? base, String record = 'a'}) => Mutation(
  id: id,
  collection: 'tasks',
  recordId: record,
  kind: MutationKind.delete,
  baseVersion: base,
);

void contract(
  Future<SyncStore> Function() open, {
  required Future<void> Function() pruneAll,
}) {
  late SyncStore store;
  setUp(() async => store = await open());

  Future<List<MutationResult>> push(List<Mutation> mutations) async =>
      (await store.push(PushRequest(mutations))).results;

  test('applies mutations in order, each on the version before it', () async {
    final results = await push([
      _put('m1', {'title': 'Buy milk', 'done': false}),
      _put('m2', {'done': true}, follows: 'm1'),
      _put('m3', {'title': 'Other'}, record: 'b'),
    ]);
    expect([for (final r in results) (r as Applied).version], [1, 2, 3]);
    final page = await store.pull(cursor: 0, limit: 10);
    expect(page.changes.first.data, {'title': 'Buy milk', 'done': true});
  });

  test(
    'answers a repeated mutation id as a duplicate with its first version',
    () async {
      await push([
        _put('m1', {'n': 1}),
      ]);
      final [again] = await push([
        _put('m1', {'n': 1}),
      ]);
      expect(again, isA<Duplicate>());
      expect((again as Duplicate).version, 1);
    },
  );

  test(
    'a stale base version conflicts and returns the current record',
    () async {
      await push([
        _put('m1', {'title': 'Buy milk'}),
      ]);
      await push([
        _put('m2', {'title': 'Theirs'}, base: 1),
      ]);
      final [conflict, follower] = await push([
        _put('m3', {'title': 'Mine'}, base: 1),
        _put('m4', {'done': true}, follows: 'm3'),
      ]);
      expect((conflict as Conflict).current?.data, {'title': 'Theirs'});
      expect(conflict.current?.version, 2);
      expect(follower, isA<Conflict>());
    },
  );

  test('creating a record that exists already is a conflict', () async {
    await push([
      _put('m1', {'title': 'First'}),
    ]);
    final [result] = await push([
      _put('m2', {'title': 'Second'}),
    ]);
    expect((result as Conflict).current?.data, {'title': 'First'});
  });

  test('a conflict applies nothing and draws no version', () async {
    await push([
      _put('m1', {'n': 1}),
    ]);
    await push([
      _put('m2', {'n': 2}, base: 99),
    ]);
    final [next] = await push([
      _put('m3', {'n': 3}, record: 'b'),
    ]);
    expect((next as Applied).version, 2);
  });

  test(
    'a delete leaves a tombstone, and a put on it starts a fresh record',
    () async {
      await push([
        _put('m1', {'title': 'Buy milk', 'note': 'x'}),
      ]);
      await push([_delete('m2', base: 1)]);
      var page = await store.pull(cursor: 1, limit: 10);
      expect(page.changes.single.deleted, isTrue);
      expect(page.changes.single.data, isNull);

      await push([
        _put('m3', {'title': 'Again'}, base: 2),
      ]);
      page = await store.pull(cursor: 2, limit: 10);
      expect(page.changes.single.data, {'title': 'Again'});
    },
  );

  test('pull pages in version order, a record appearing once at its latest version', () async {
    await push([
      for (var i = 0; i < 5; i++) _put('m$i', {'n': i}, record: 'r$i'),
    ]);
    await push([
      _put('m9', {'n': 9}, base: 1, record: 'r0'),
    ]);
    final first = await store.pull(cursor: 0, limit: 2);
    expect(first.changes.map((c) => c.id), ['r1', 'r2']);
    expect(first.hasMore, isTrue);
    final rest = await store.pull(cursor: first.cursor, limit: 10);
    expect(rest.changes.map((c) => (c.id, c.version)), [
      ('r3', 4),
      ('r4', 5),
      ('r0', 6),
    ]);
    expect(rest.hasMore, isFalse);
    final none = await store.pull(cursor: rest.cursor, limit: 10);
    expect(none.changes, isEmpty);
    expect(none.cursor, rest.cursor);
  });

  test('keeps nested JSON values as they were sent', () async {
    const data = {
      'tags': ['a', 'b'],
      'meta': {'x': 1, 'y': null},
      'ratio': 0.5,
    };
    await push([_put('m1', data)]);
    expect((await store.pull(cursor: 0, limit: 1)).changes.single.data, data);
  });

  test(
    'a cursor older than pruned tombstones is told to resync; cursor 0 is not',
    () async {
      await push([
        _put('m1', {'n': 1}, record: 'x'),
        _put('m2', {'n': 2}, record: 'y'),
      ]);
      await push([_delete('m3', base: 1, record: 'x')]);
      await pruneAll();
      expect((await store.pull(cursor: 2, limit: 10)).resync, isTrue);
      final fresh = await store.pull(cursor: 0, limit: 10);
      expect(fresh.resync, isFalse);
      expect(fresh.changes.map((c) => c.id), ['y']);
      expect((await store.pull(cursor: 3, limit: 10)).resync, isFalse);
    },
  );
}

/// Empties the test database, creating it first if needed.
Future<void> _resetDatabase(String url) async {
  Connection connection;
  try {
    connection = await Connection.openFromUrl(url);
  } on ServerException catch (e) {
    if (e.code != '3D000') rethrow; // anything but "database does not exist"
    final uri = Uri.parse(url);
    final admin = await Connection.openFromUrl(
      uri.replace(path: '/postgres').toString(),
    );
    await admin.execute('create database "${uri.pathSegments.single}"');
    await admin.close();
    connection = await Connection.openFromUrl(url);
  }
  await connection.execute(
    'drop table if exists sync_records, sync_applied, sync_state',
  );
  await connection.execute('drop sequence if exists sync_version');
  await connection.close();
}
