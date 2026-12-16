import 'dart:io';
import 'dart:math';

import 'package:outbox_sync/outbox_sync.dart';
import 'package:outbox_sync_protocol/outbox_sync_protocol.dart';
import 'package:test/test.dart';

import 'package:outbox_sync/testing.dart';

import 'support/faulty_transport.dart';
import 'support/task.dart';

/// Randomised runs under injected network faults: requests that never arrive,
/// answers that are lost, requests delivered twice, and old pushes delivered late.
/// Each run is seeded, so a failure names the seed that reproduces it.
void main() {
  final injected = {for (final f in Fault.values) f: 0};
  tearDownAll(() {
    final tally = [
      for (final MapEntry(:key, :value) in injected.entries)
        '${key.name} $value',
    ];
    stdout.writeln('faults injected: ${tally.join(', ')}');
  });

  group('one device, so no conflicts', () {
    for (var seed = 1; seed <= 40; seed++) {
      test('every queued edit is applied exactly once, in order (seed $seed)', () async {
        final random = Random(seed);
        final server = MemorySyncServer();
        final transport = FaultyTransport(
          MemoryTransport(server),
          seed: seed,
          faultRate: 0.4,
        );
        final client = openClient(transport: transport);
        addTearDown(client.close);
        final store = client.collection(tasks);

        // A model of what the device holds; every operation changes something.
        final model = <String, Task>{};
        var edits = 0, counter = 0, conflicts = 0;
        for (var step = 0; step < 120; step++) {
          final id = 'r${random.nextInt(6)}';
          final roll = random.nextInt(10);
          if (roll < 2) {
            // Offline for a stretch, then back, while edits keep coming.
            transport.offline = !transport.offline;
          } else if (roll < 4) {
            conflicts += (await _trySync(client))?.conflicts ?? 0;
          } else if (roll < 5 && model.containsKey(id)) {
            await store.delete(id);
            model.remove(id);
            edits++;
          } else {
            final task = Task(title: 't${counter++}', done: random.nextBool());
            await store.put(id, task);
            model[id] = task;
            edits++;
          }
        }

        transport
          ..offline = false
          ..faultRate = 0;
        conflicts += (await client.syncNow()).conflicts;
        transport.counts.forEach((f, n) => injected[f] = injected[f]! + n);
        expect(
          conflicts,
          0,
          reason: 'a retried edit is a duplicate, never a conflict with itself',
        );

        expect(await client.watchPendingCount().first, 0);
        expect(
          server.appliedCount,
          edits,
          reason: 'each edit applied once: none lost, none twice',
        );
        for (final MapEntry(key: id, value: task) in model.entries) {
          expect(
            server.record('tasks', id)?.data,
            task.toJson(),
            reason: 'last edit wins on $id',
          );
        }
        final live = await store.watchAll().first;
        expect({for (final r in live) r.id: r.value}, model);
        expect(live.every((r) => r.state == SyncState.synced), isTrue);
      });
    }
  });

  group('three devices racing', () {
    for (final strategy in ConflictStrategy.values) {
      for (var seed = 1; seed <= 20; seed++) {
        test(
          '${strategy.name}: all devices converge on the server state (seed $seed)',
          () async {
            final random = Random(seed * 7919);
            final server = MemorySyncServer();
            final collection = tasksWith(strategy);
            final devices = [
              for (var d = 0; d < 3; d++)
                () {
                  final transport = FaultyTransport(
                    MemoryTransport(server),
                    seed: seed * 10 + d,
                  );
                  final client = openClient(
                    transport: transport,
                    collection: collection,
                  );
                  addTearDown(client.close);
                  return (client, client.collection(collection), transport);
                }(),
            ];

            var counter = 0;
            for (var step = 0; step < 150; step++) {
              final (client, store, transport) =
                  devices[random.nextInt(devices.length)];
              final id = 'r${random.nextInt(4)}';
              final roll = random.nextInt(10);
              final current = await store.get(id);
              if (roll < 1) {
                transport.offline = !transport.offline;
              } else if (roll < 4) {
                await _trySync(client);
              } else if (roll < 5 && current?.value != null) {
                await store.delete(id);
              } else if (current?.value != null && random.nextBool()) {
                await store.update(
                  id,
                  (t) => random.nextBool()
                      ? t.copyWith(title: 't${counter++}')
                      : t.copyWith(note: 'n${counter++}'),
                );
              } else {
                await store.put(id, Task(title: 't${counter++}'));
              }
            }

            // Back online with no faults: sync until nothing changes.
            for (final (_, _, transport) in devices) {
              transport.counts.forEach(
                (f, n) => injected[f] = injected[f]! + n,
              );
              transport
                ..offline = false
                ..faultRate = 0;
            }
            for (var round = 0; round < 3; round++) {
              for (final (client, _, _) in devices) {
                await client.syncNow();
              }
            }

            for (final (i, (client, store, _)) in devices.indexed) {
              expect(
                await client.watchPendingCount().first,
                0,
                reason: 'device $i has nothing left',
              );
              final live = {
                for (final r in await store.watchAll().first)
                  r.id: r.value!.toJson(),
              };
              final onServer = {
                for (var r = 0; r < 4; r++)
                  if (server.record('tasks', 'r$r') case final rec?
                      when !rec.deleted)
                    'r$r': rec.data,
              };
              expect(live, onServer, reason: 'device $i matches the server');
            }
          },
        );
      }
    }
  });

  test('a flapping connection still delivers everything, once', () async {
    final server = MemorySyncServer();
    final flapping = _Flapping(MemoryTransport(server));
    final client = openClient(transport: flapping);
    addTearDown(client.close);
    final store = client.collection(tasks);
    for (var i = 0; i < 50; i++) {
      await store.put('r${i % 10}', Task(title: 't$i'));
    }
    var attempts = 0;
    while (await client.watchPendingCount().first > 0 || attempts == 0) {
      attempts++;
      await _trySync(client);
      expect(attempts, lessThan(20), reason: 'progress is made between drops');
    }
    expect(server.appliedCount, 50);
    expect(server.record('tasks', 'r9')?.data?['title'], 't49');
  });
}

/// Runs a sync, swallowing the injected failure: the next one retries.
Future<SyncReport?> _trySync(OutboxSync client) async {
  try {
    return await client.syncNow();
  } on Exception {
    return null; // expected under faults
  }
}

/// Every other request is handled by the server but its answer is lost, as when a
/// connection drops mid-request.
final class _Flapping implements SyncTransport {
  _Flapping(this.inner);
  final SyncTransport inner;
  var _drop = false;

  Future<T> _flap<T>(Future<T> Function() send) async {
    _drop = !_drop;
    final answer = await send();
    if (_drop) throw Exception('connection dropped');
    return answer;
  }

  @override
  Future<PushResponse> push(PushRequest request) =>
      _flap(() => inner.push(request));

  @override
  Future<PullResponse> pull({required int cursor, required int limit}) =>
      _flap(() => inner.pull(cursor: cursor, limit: limit));
}
