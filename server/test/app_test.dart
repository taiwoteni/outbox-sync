import 'dart:convert';

import 'package:outbox_sync_protocol/outbox_sync_protocol.dart';
import 'package:outbox_sync_server/server.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

void main() {
  late MemorySyncStore store;
  late Handler handler;

  setUp(() {
    store = MemorySyncStore();
    handler = buildHandler(store);
  });

  Future<Response> get(String path) =>
      Future.value(handler(Request('GET', Uri.parse('http://localhost$path'))));

  Future<Response> post(String path, Object body) => Future.value(
    handler(
      Request(
        'POST',
        Uri.parse('http://localhost$path'),
        body: body is String ? body : jsonEncode(body),
      ),
    ),
  );

  Future<JsonMap> jsonOf(Response response) async =>
      jsonDecode(await response.readAsString()) as JsonMap;

  Future<PushResponse> push(List<Mutation> mutations) async {
    final response = await post('/sync/push', PushRequest(mutations).toJson());
    expect(response.statusCode, 200);
    return PushResponse.fromJson(await jsonOf(response));
  }

  Mutation put(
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

  test('health is live', () async {
    final response = await get('/health/live');
    expect(response.statusCode, 200);
    expect(await response.readAsString(), 'ok');
  });

  test('a push is applied in order, and a chained mutation applies on the version before it', () async {
    final result = await push([
      put('m1', {'title': 'Buy milk', 'done': false}),
      put('m2', {'done': true}, follows: 'm1'),
      put('m3', {'title': 'Other'}, record: 'b'),
    ]);
    expect(result.results.map((r) => r.toJson()), [
      {'mutationId': 'm1', 'status': 'applied', 'version': 1},
      {'mutationId': 'm2', 'status': 'applied', 'version': 2},
      {'mutationId': 'm3', 'status': 'applied', 'version': 3},
    ]);
  });

  test(
    'the same mutation sent again is a duplicate with its first version',
    () async {
      await push([
        put('m1', {'title': 'Buy milk'}),
      ]);
      final again = await push([
        put('m1', {'title': 'Buy milk'}),
      ]);
      expect(again.results.single.toJson(), {
        'mutationId': 'm1',
        'status': 'duplicate',
        'version': 1,
      });
    },
  );

  test(
    'a stale base version is a conflict that returns the current record',
    () async {
      await push([
        put('m1', {'title': 'Buy milk'}),
      ]);
      await push([
        put('m2', {'title': 'Theirs'}, base: 1),
      ]);
      final stale = await push([
        put('m3', {'title': 'Mine'}, base: 1),
        put('m4', {'done': true}, follows: 'm3'),
      ]);
      final [first, second] = stale.results;
      expect(first, isA<Conflict>());
      expect((first as Conflict).current?.data, {'title': 'Theirs'});
      expect(second, isA<Conflict>());
    },
  );

  test(
    'a delete leaves a tombstone, and a put on it starts a fresh record',
    () async {
      await push([
        put('m1', {'title': 'Buy milk', 'note': 'x'}),
      ]);
      await push([
        Mutation(
          id: 'm2',
          collection: 'tasks',
          recordId: 'a',
          kind: MutationKind.delete,
          baseVersion: 1,
        ),
      ]);
      var page = PullResponse.fromJson(
        await jsonOf(await get('/sync/pull?cursor=0')),
      );
      expect(page.changes.single.deleted, isTrue);

      await push([
        put('m3', {'title': 'Again'}, base: 2),
      ]);
      page = PullResponse.fromJson(
        await jsonOf(await get('/sync/pull?cursor=2')),
      );
      expect(page.changes.single.data, {'title': 'Again'});
    },
  );

  test('pull pages through changes in version order', () async {
    await push([
      for (var i = 0; i < 5; i++) put('m$i', {'n': i}, record: 'r$i'),
    ]);
    final first = PullResponse.fromJson(
      await jsonOf(await get('/sync/pull?cursor=0&limit=2')),
    );
    expect(first.changes.map((c) => c.version), [1, 2]);
    expect(first.hasMore, isTrue);
    final rest = PullResponse.fromJson(
      await jsonOf(await get('/sync/pull?cursor=${first.cursor}&limit=10')),
    );
    expect(rest.changes.map((c) => c.version), [3, 4, 5]);
    expect(rest.hasMore, isFalse);
    expect(rest.cursor, 5);
  });

  test('a cursor older than pruned tombstones is told to resync', () async {
    await push([
      put('m1', {'n': 1}, record: 'x'),
      put('m2', {'n': 2}, record: 'y'),
    ]);
    await push([
      Mutation(
        id: 'm3',
        collection: 'tasks',
        recordId: 'x',
        kind: MutationKind.delete,
        baseVersion: 1,
      ),
    ]);
    store.pruneTombstones(through: 3);
    final page = PullResponse.fromJson(
      await jsonOf(await get('/sync/pull?cursor=2')),
    );
    expect(page.resync, isTrue);
    final fresh = PullResponse.fromJson(
      await jsonOf(await get('/sync/pull?cursor=0')),
    );
    expect(fresh.changes.map((c) => c.id), ['y']);
  });

  for (final (name, body) in [
    ('not JSON', 'nope'),
    ('an array', '[]'),
    (
      'a mutation with no id',
      '{"mutations":[{"collection":"t","recordId":"r","kind":"put"}]}',
    ),
    (
      'an unknown kind',
      '{"mutations":[{"id":"m","collection":"t","recordId":"r","kind":"upsert"}]}',
    ),
  ]) {
    test('rejects a push that is $name as a problem detail', () async {
      final response = await post('/sync/push', body);
      expect(response.statusCode, 400);
      expect(response.mimeType, 'application/problem+json');
    });
  }

  test('rejects a push over the batch limit', () async {
    final response = await post(
      '/sync/push',
      PushRequest([
        for (var i = 0; i <= maxPushBatch; i++) put('m$i', {}, record: 'r$i'),
      ]).toJson(),
    );
    expect(response.statusCode, 400);
  });

  for (final query in [
    'cursor=-1',
    'cursor=x',
    'limit=0',
    'limit=${maxPullLimit + 1}',
  ]) {
    test('rejects a pull with $query', () async {
      final response = await get('/sync/pull?$query');
      expect(response.statusCode, 400);
      expect((await jsonOf(response))['detail'], isA<String>());
    });
  }

  test('an unknown route is a 404 problem detail', () async {
    final response = await get('/nope');
    expect(response.statusCode, 404);
    expect(response.mimeType, 'application/problem+json');
  });
}
