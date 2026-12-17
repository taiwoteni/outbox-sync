# outbox_sync

Offline-first sync for Dart and Flutter. Every read and write goes to a local [drift](https://pub.dev/packages/drift) database. Each write also lands in an outbox, which is pushed to the server in order and settled per collection when it races another device.

## Install

```sh
dart pub add outbox_sync
```

## Use

```dart
import 'package:drift/native.dart';
import 'package:outbox_sync/outbox_sync.dart';

final tasks = SyncCollection<Task>(
  name: 'tasks',
  fromJson: Task.fromJson,
  toJson: (t) => t.toJson(),
  strategy: ConflictStrategy.fieldMerge, // or lastWriteWins
);

Future<void> main() async {
  final sync = OutboxSync.open(
    executor: NativeDatabase.memory(), // in a Flutter app: a file, via drift_flutter
    collections: [tasks],
    transport: myTransport,            // a SyncTransport for your server
  );
  final store = sync.collection(tasks);

  await store.put(newId(), Task(title: 'Buy milk')); // works offline
  store.watchAll().listen((records) {
    for (final r in records) print('${r.value?.title}: ${r.state.name}'); // pending, synced or conflicted
  });

  await sync.syncNow(); // push the outbox, then pull what changed
}
```

## How conflicts are settled

The server applies an edit only if the record is still at the version the edit was based on. If it isn't, the server applies nothing and returns its current copy, and the client settles the conflict using the collection's strategy:

- **`fieldMerge`** (default): a three-way merge per field against the last copy both sides shared. A field only one side changed keeps that change. If both sides changed a field to different values, the server's value stays and the local one is kept in `Synced.conflict`, for the app to dismiss or restore.
- **`lastWriteWins`**: the whole record from the last device to reach the server wins.

Under either strategy, a delete beats an edit, whichever side it came from.

The [conflicts guide](https://github.com/taiwoteni/outbox-sync/blob/main/docs/conflicts.md) walks through a conflict step by step, with diagrams.

## Testing your app

`package:outbox_sync/testing.dart` has an in-memory server with the reference server's rules, so tests can sync several clients without a network:

```dart
import 'package:outbox_sync/testing.dart';

final server = MemorySyncServer();
final phone = OutboxSync.open(executor: NativeDatabase.memory(), collections: [tasks], transport: server.transport);
final laptop = OutboxSync.open(executor: NativeDatabase.memory(), collections: [tasks], transport: server.transport);
```

## Learn more

The source, the decision records, the reference server and the example app are in the [repository](https://github.com/taiwoteni/outbox-sync).
