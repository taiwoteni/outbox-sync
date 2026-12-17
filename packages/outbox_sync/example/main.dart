// Two devices sync a task through an in-memory server, and settle an edit they
// both made while apart. Run it from packages/outbox_sync:
//
//   dart run example/main.dart
//
// A real app passes `HttpSyncTransport(Uri.parse('https://your.server/'))`, opens
// its database in a file, and calls `start()` to sync in the background.
// ignore_for_file: avoid_print

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:outbox_sync/outbox_sync.dart';
import 'package:outbox_sync/testing.dart';

final class Task {
  const Task({required this.title, this.done = false});

  factory Task.fromJson(JsonMap json) =>
      Task(title: json['title'] as String, done: json['done'] == true);

  final String title;
  final bool done;

  JsonMap toJson() => {'title': title, 'done': done};

  @override
  String toString() => done ? '$title (done)' : title;
}

/// Field merge is the default: edits to different fields both survive.
final tasks = SyncCollection<Task>(
  name: 'tasks',
  fromJson: Task.fromJson,
  toJson: (t) => t.toJson(),
);

Future<void> main() async {
  // Two devices in one process, each with its own database.
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final server = MemorySyncServer();
  OutboxSync device() => OutboxSync.open(
    executor: NativeDatabase.memory(),
    collections: [tasks],
    transport: server.transport,
  );
  final phone = device(), laptop = device();
  final phoneTasks = phone.collection(tasks);
  final laptopTasks = laptop.collection(tasks);

  final id = newId();
  await phoneTasks.put(id, const Task(title: 'Buy milk'));
  print('Phone, before syncing: ${(await phoneTasks.get(id))?.state.name}');
  await phone.syncNow();
  await laptop.syncNow();
  print('Laptop sees: ${(await laptopTasks.get(id))?.value}');

  // Both edit before syncing: the phone ticks it off, the laptop renames it.
  await phoneTasks.update(id, (t) => Task(title: t.title, done: true));
  await laptopTasks.update(
    id,
    (t) => Task(title: 'Buy oat milk', done: t.done),
  );
  await laptop.syncNow();
  final report = await phone.syncNow(); // meets the laptop's edit and merges
  await laptop.syncNow();

  print('Conflicts the phone settled: ${report.conflicts}');
  print('Phone: ${(await phoneTasks.get(id))?.value}');
  print('Laptop: ${(await laptopTasks.get(id))?.value}');

  await phone.close();
  await laptop.close();
}
