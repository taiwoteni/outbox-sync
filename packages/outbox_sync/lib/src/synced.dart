import 'resolve.dart';

/// Where a record stands with the server.
enum SyncState {
  /// The server has every local edit.
  synced,

  /// Local edits are waiting in the outbox.
  pending,

  /// A conflict overruled local edits. They are kept in [Synced.conflict] until the
  /// app dismisses or restores them.
  conflicted,
}

/// A record as the app sees it, with its sync state.
final class Synced<T> {
  /// Creates the view.
  const Synced({
    required this.id,
    required this.value,
    required this.state,
    required this.pendingEdits,
    required this.updatedAt,
    this.conflict,
  });

  /// The record's id.
  final String id;

  /// The record, or null if it has been deleted.
  final T? value;

  /// Where it stands with the server.
  final SyncState state;

  /// How many local edits are waiting for the server.
  final int pendingEdits;

  /// The local edits a conflict overruled, if any.
  final ConflictInfo? conflict;

  /// When the record last changed on this device. For display only.
  final DateTime updatedAt;

  /// Whether the record has been deleted.
  bool get deleted => value == null;

  @override
  String toString() => 'Synced($id, ${state.name}, $value)';
}
