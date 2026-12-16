import 'package:flutter/foundation.dart' show immutable;
import 'package:outbox_sync/outbox_sync.dart';

/// A to-do item: the record the demo syncs.
@immutable
final class Task {
  /// Creates a task.
  const Task({required this.title, this.done = false, required this.createdAt});

  /// Reads a task from its JSON form.
  factory Task.fromJson(JsonMap json) => Task(
    title: json['title'] as String? ?? '',
    done: json['done'] == true,
    createdAt: json['createdAt'] as int? ?? 0,
  );

  /// What to do.
  final String title;

  /// Whether it's done.
  final bool done;

  /// When it was made, in milliseconds since the epoch, for ordering the list.
  /// Sync never reads it.
  final int createdAt;

  /// This task with some fields changed.
  Task copyWith({String? title, bool? done}) => Task(
    title: title ?? this.title,
    done: done ?? this.done,
    createdAt: createdAt,
  );

  /// The JSON form, every field included.
  JsonMap toJson() => {'title': title, 'done': done, 'createdAt': createdAt};
}

/// The collection the demo syncs. Field merge: two devices editing different
/// fields of a task both keep their change.
final tasks = SyncCollection<Task>(
  name: 'tasks',
  fromJson: Task.fromJson,
  toJson: (t) => t.toJson(),
);
