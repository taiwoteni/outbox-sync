// A push as a client sends it, and the server's answer as the client reads it.
// Run it from packages/outbox_sync_protocol:
//
//   dart run example/main.dart
// ignore_for_file: avoid_print

import 'dart:convert';

import 'package:outbox_sync_protocol/outbox_sync_protocol.dart';

void main() {
  // Two edits of one record: the first names the version it builds on, the second
  // follows the first, since the client can't know the version it will produce.
  final request = PushRequest([
    Mutation(
      id: 'm-1',
      collection: 'tasks',
      recordId: 'a',
      kind: MutationKind.put,
      patch: {'title': 'Buy oat milk'},
      baseVersion: 41,
    ),
    Mutation(
      id: 'm-2',
      collection: 'tasks',
      recordId: 'a',
      kind: MutationKind.put,
      patch: {'done': true},
      follows: 'm-1',
    ),
  ]);
  print('POST /sync/push ${jsonEncode(request.toJson())}');

  // Another device changed the record first, so neither edit applies.
  const current = ServerRecord(
    collection: 'tasks',
    id: 'a',
    version: 42,
    data: {'title': 'Buy almond milk', 'done': false},
  );
  final body = jsonEncode(
    const PushResponse([
      Conflict('m-1', current: current),
      Conflict('m-2', current: current),
    ]).toJson(),
  );
  print('answer $body');

  final response = PushResponse.fromJson(jsonDecode(body) as JsonMap);
  for (final result in response.results) {
    final outcome = switch (result) {
      Applied(:final version) => 'applied as version $version',
      Duplicate(:final version) => 'already applied, as version $version',
      Conflict(:final current) =>
        'conflict: the record is at version ${current?.version}',
    };
    print('${result.mutationId}: $outcome');
  }
}
