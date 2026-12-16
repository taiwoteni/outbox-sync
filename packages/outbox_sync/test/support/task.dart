import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:outbox_sync/outbox_sync.dart';

/// The record type the tests sync.
final class Task {
  const Task({required this.title, this.done = false, this.note});

  factory Task.fromJson(JsonMap json) => Task(
    title: json['title']! as String,
    done: json['done'] == true,
    note: json['note'] as String?,
  );

  final String title;
  final bool done;
  final String? note;

  Task copyWith({String? title, bool? done, String? note}) => Task(
    title: title ?? this.title,
    done: done ?? this.done,
    note: note ?? this.note,
  );

  JsonMap toJson() => {'title': title, 'done': done, 'note': note};

  @override
  bool operator ==(Object other) =>
      other is Task &&
      other.title == title &&
      other.done == done &&
      other.note == note;

  @override
  int get hashCode => Object.hash(title, done, note);

  @override
  String toString() => 'Task($title, done: $done, note: $note)';
}

SyncCollection<Task> tasksWith(
  ConflictStrategy strategy, {
  String name = 'tasks',
}) => SyncCollection<Task>(
  name: name,
  fromJson: Task.fromJson,
  toJson: (t) => t.toJson(),
  strategy: strategy,
);

final tasks = tasksWith(ConflictStrategy.fieldMerge);

/// A client on a fresh in-memory database.
OutboxSync openClient({
  SyncTransport? transport,
  SyncCollection<Task>? collection,
}) {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  return OutboxSync.open(
    executor: NativeDatabase.memory(),
    collections: [collection ?? tasks],
    transport: transport,
  );
}
