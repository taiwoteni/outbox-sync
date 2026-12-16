import 'package:outbox_sync_protocol/outbox_sync_protocol.dart';

import 'resolve.dart';

/// A kind of record the app syncs: its name, how it turns into JSON and back, and
/// how its conflicts are settled.
///
/// Records are stored and sent as flat JSON objects. Conflicts are settled per
/// top-level field, so a nested object counts as one value.
final class SyncCollection<T> {
  /// Defines a collection. [name] must be the same on every device and the server.
  const SyncCollection({
    required this.name,
    required this.fromJson,
    required this.toJson,
    this.strategy = ConflictStrategy.fieldMerge,
  });

  /// The collection's name on the wire.
  final String name;

  /// Builds a value from its JSON form.
  final T Function(JsonMap json) fromJson;

  /// The value's JSON form. Give every field, including nulls.
  final JsonMap Function(T value) toJson;

  /// How conflicts in this collection are settled.
  final ConflictStrategy strategy;

  @override
  String toString() => 'SyncCollection($name, ${strategy.name})';
}
