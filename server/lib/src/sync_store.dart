import 'package:outbox_sync_protocol/outbox_sync_protocol.dart';

/// Where the server keeps records. The routes speak only to this, so the in-memory
/// store and the Postgres one are interchangeable.
abstract interface class SyncStore {
  /// Applies each mutation, in order, if its record is still at the version it
  /// builds on. A mutation id already applied is answered as a duplicate.
  Future<PushResponse> push(PushRequest request);

  /// Up to [limit] records changed after [cursor], oldest change first.
  Future<PullResponse> pull({required int cursor, required int limit});
}

/// A store in memory: lost on restart. For tests and the first runs of the demo.
final class MemorySyncStore implements SyncStore {
  int _sequence = 0;
  final _records = <(String, String), ServerRecord>{};
  final _applied = <String, int>{};

  /// The highest version among pruned tombstones. A cursor older than this may have
  /// missed a delete, so it gets a resync answer.
  int _pruneHorizon = 0;

  @override
  Future<PushResponse> push(PushRequest request) async =>
      PushResponse([for (final m in request.mutations) _apply(m)]);

  MutationResult _apply(Mutation m) {
    if (_applied[m.id] case final version?) {
      return Duplicate(m.id, version: version);
    }
    final key = (m.collection, m.recordId);
    final current = _records[key];
    final int? expected;
    if (m.follows case final follows?) {
      expected = _applied[follows];
      // The mutation it follows was not applied, so this one can't be either.
      if (expected == null) return Conflict(m.id, current: current);
    } else {
      expected = m.baseVersion;
    }
    if (current?.version != expected) return Conflict(m.id, current: current);

    final version = ++_sequence;
    _records[key] = switch (m.kind) {
      // A put on a tombstone starts a fresh record.
      MutationKind.put => ServerRecord(
        collection: m.collection,
        id: m.recordId,
        version: version,
        data: applyPatch(current?.data ?? const {}, m.patch),
      ),
      MutationKind.delete => ServerRecord(
        collection: m.collection,
        id: m.recordId,
        version: version,
        deleted: true,
      ),
    };
    _applied[m.id] = version;
    return Applied(m.id, version: version);
  }

  @override
  Future<PullResponse> pull({required int cursor, required int limit}) async {
    // Cursor 0 has nothing to miss, so it never needs a resync.
    if (cursor != 0 && cursor < _pruneHorizon) {
      return const PullResponse.resync(cursor: 0);
    }
    final newer = _records.values.where((r) => r.version > cursor).toList()
      ..sort((a, b) => a.version.compareTo(b.version));
    final page = newer.take(limit).toList();
    return PullResponse(
      changes: page,
      cursor: page.isEmpty ? cursor : page.last.version,
      hasMore: newer.length > limit,
    );
  }

  /// Drops tombstones last changed at or before version [through].
  void pruneTombstones({required int through}) {
    final old = _records.entries
        .where((e) => e.value.deleted && e.value.version <= through)
        .toList();
    for (final e in old) {
      _records.remove(e.key);
      if (e.value.version > _pruneHorizon) _pruneHorizon = e.value.version;
    }
  }
}
