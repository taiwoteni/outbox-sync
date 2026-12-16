@Tags(['e2e'])
library;

import 'dart:io';

import 'package:outbox_sync/outbox_sync.dart';
import 'package:test/test.dart';

import 'support/task.dart';

/// Two clients against the real server and Postgres, over HTTP.
void main() {
  final url = Platform.environment['SYNC_SERVER_URL'];
  final run = '${DateTime.now().microsecondsSinceEpoch}';

  (OutboxSync, CollectionStore<Task>) device(ConflictStrategy strategy) {
    final transport = HttpSyncTransport(Uri.parse(url!));
    // Not the demo's 'tasks': the stack under test may be the one the demo page shows.
    final collection = tasksWith(strategy, name: 'e2e_tasks');
    final client = openClient(transport: transport, collection: collection);
    addTearDown(() async {
      await client.close();
      transport.close();
    });
    return (client, client.collection(collection));
  }

  group(
    'against the reference server',
    skip: url == null ? 'set SYNC_SERVER_URL (make e2e)' : false,
    () {
      test('an edit on one device reaches the other, and a race on different fields merges', () async {
        final id = 'merge-$run';
        final (phone, phoneTasks) = device(ConflictStrategy.fieldMerge);
        final (laptop, laptopTasks) = device(ConflictStrategy.fieldMerge);
        await phoneTasks.put(id, const Task(title: 'Buy milk'));
        await phone.syncNow();
        await laptop.syncNow();
        expect((await laptopTasks.get(id))?.value?.title, 'Buy milk');

        await phoneTasks.update(id, (t) => t.copyWith(done: true));
        await laptopTasks.update(id, (t) => t.copyWith(note: 'oat'));
        await phone.syncNow();
        final report = await laptop.syncNow();
        await phone.syncNow();

        expect(report.conflicts, 1);
        const merged = Task(title: 'Buy milk', done: true, note: 'oat');
        expect((await phoneTasks.get(id))?.value, merged);
        expect((await laptopTasks.get(id))?.state, SyncState.synced);
      });

      test('a delete beats a concurrent edit', () async {
        final id = 'delete-$run';
        final (phone, phoneTasks) = device(ConflictStrategy.lastWriteWins);
        final (laptop, laptopTasks) = device(ConflictStrategy.lastWriteWins);
        await phoneTasks.put(id, const Task(title: 'Doomed'));
        await phone.syncNow();
        await laptop.syncNow();

        await phoneTasks.delete(id);
        await laptopTasks.update(id, (t) => t.copyWith(done: true));
        await phone.syncNow();
        await laptop.syncNow();

        final record = await laptopTasks.get(id);
        expect(record?.deleted, isTrue);
        expect(record?.conflict?.deletedRemotely, isTrue);
      });
    },
  );
}
