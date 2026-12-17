import 'dart:convert';

import '../transport.dart';

import 'package:outbox_sync_protocol/outbox_sync_protocol.dart';

/// A sync server in memory, with the reference server's rules: for testing an app's
/// sync without a network or a database. Connect clients through [transport].
final class MemorySyncServer {
  int _sequence = 0;
  final _records = <(String, String), ServerRecord>{};
  final _applied = <String, int>{};

  /// How many times a pushed mutation was applied. With deduplication working, each
  /// mutation id counts once however often it arrives.
  int get appliedCount => _applied.length;

  /// The highest version among pruned tombstones. A client whose cursor is older
  /// may have missed a delete, so it is told to resync.
  int pruneHorizon = 0;

  /// A new transport to this server, for one client.
  MemoryTransport get transport => MemoryTransport(this);

  /// The current record, or null.
  ServerRecord? record(String collection, String id) =>
      _records[(collection, id)];

  /// Applies each mutation if the record is still at the version it builds on.
  PushResponse push(PushRequest request) =>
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
      if (expected == null) return Conflict(m.id, current: current);
    } else {
      expected = m.baseVersion;
    }
    if (current?.version != expected) return Conflict(m.id, current: current);

    final version = ++_sequence;
    _records[key] = switch (m.kind) {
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

  /// Up to [limit] records changed after [cursor], oldest change first.
  PullResponse pull({required int cursor, required int limit}) {
    if (cursor != 0 && cursor < pruneHorizon) {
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

  /// Writes a record directly, as another device's synced edit would.
  ServerRecord write(String collection, String id, JsonMap? data) {
    final version = ++_sequence;
    return _records[(collection, id)] = ServerRecord(
      collection: collection,
      id: id,
      version: version,
      data: data,
      deleted: data == null,
    );
  }

  /// Forgets every applied mutation id, as the retention job does with old ones. A
  /// mutation sent again after this meets a conflict instead of a duplicate.
  void forgetMutationIds() => _applied.clear();

  /// Drops every tombstone, as the retention job does.
  void pruneTombstones() {
    final tombstones = _records.entries.where((e) => e.value.deleted).toList();
    for (final e in tombstones) {
      _records.remove(e.key);
      if (e.value.version > pruneHorizon) pruneHorizon = e.value.version;
    }
  }
}

/// A transport to a [MemorySyncServer] that sends every message through its JSON
/// form, as HTTP would, so encoding mistakes show up in tests.
final class MemoryTransport implements SyncTransport {
  /// Creates a transport to [server].
  MemoryTransport(this.server);

  /// The server it talks to.
  final MemorySyncServer server;

  /// Pushes sent, for assertions.
  final pushes = <PushRequest>[];

  @override
  Future<PushResponse> push(PushRequest request) async {
    final sent = PushRequest.fromJson(_roundTrip(request.toJson()));
    pushes.add(sent);
    return PushResponse.fromJson(_roundTrip(server.push(sent).toJson()));
  }

  @override
  Future<PullResponse> pull({required int cursor, required int limit}) async =>
      PullResponse.fromJson(
        _roundTrip(server.pull(cursor: cursor, limit: limit).toJson()),
      );

  static JsonMap _roundTrip(JsonMap json) =>
      jsonDecode(jsonEncode(json)) as JsonMap;
}
