import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:outbox_sync_protocol/outbox_sync_protocol.dart';

import '../ids.dart';
import '../resolve.dart';
import 'database.dart';

/// What applying one push's results changed.
typedef PushOutcome = ({int acknowledged, int conflicts});

/// The local store and its outbox. Every method that changes rows runs in one
/// transaction, so a crash never leaves a record and its outbox out of step.
final class LocalStore {
  /// Wraps [db]. [now] stamps display times; [newMutationId] names outbox entries.
  LocalStore(
    this.db, {
    DateTime Function()? now,
    String Function()? newMutationId,
  }) : _now = now ?? DateTime.now,
       _newMutationId = newMutationId ?? newId;

  /// The database underneath.
  final SyncDatabase db;
  final DateTime Function() _now;
  final String Function() _newMutationId;

  /// Called after each local write that queued an edit.
  void Function()? onWrite;

  static const _cursorKey = 'cursor';
  static const _resyncKey = 'resync';

  // Reads.

  /// The record's row, deleted or not, or null if this device has never seen it.
  Future<RecordRow?> row(String collection, String id) =>
      _rowQuery(collection, id).getSingleOrNull();

  /// The record's row as it changes.
  Stream<RecordRow?> watchRow(String collection, String id) =>
      _rowQuery(collection, id).watchSingleOrNull();

  /// The collection's live records, by id, as they change.
  Stream<List<RecordRow>> watchCollection(String collection) =>
      (db.select(db.records)
            ..where(
              (r) => r.collection.equals(collection) & r.deleted.equals(false),
            )
            ..orderBy([(r) => OrderingTerm.asc(r.id)]))
          .watch();

  /// The collection's records with a conflict to look at, deleted ones included.
  Stream<List<RecordRow>> watchConflicts(String collection) =>
      (db.select(db.records)
            ..where(
              (r) => r.collection.equals(collection) & r.conflict.isNotNull(),
            )
            ..orderBy([(r) => OrderingTerm.asc(r.id)]))
          .watch();

  /// The number of edits waiting for the server, as it changes.
  Stream<int> watchPendingCount() {
    final count = db.outbox.seq.count();
    return (db.selectOnly(
      db.outbox,
    )..addColumns([count])).map((r) => r.read(count)!).watchSingle();
  }

  /// The number of edits waiting for the server.
  Future<int> pendingCount() => watchPendingCount().first;

  SimpleSelectStatement<$RecordsTable, RecordRow> _rowQuery(
    String collection,
    String id,
  ) =>
      db.select(db.records)
        ..where((r) => r.collection.equals(collection) & r.id.equals(id));

  // Local writes.

  /// Changes one record and queues the edit, in one transaction.
  ///
  /// [change] gets the current local view (null if absent or deleted) and returns
  /// the new one, or null to delete. Fields it doesn't change aren't sent.
  Future<void> write(
    String collection,
    String id,
    JsonMap? Function(JsonMap? current) change,
  ) async {
    if (await _write(collection, id, change)) onWrite?.call();
  }

  Future<bool> _write(
    String collection,
    String id,
    JsonMap? Function(JsonMap? current) change,
  ) => db.transaction(() async {
    final existing = await row(collection, id);
    final current = existing == null || existing.deleted
        ? null
        : _decode(existing.data);
    final next = change(current);

    final MutationKind kind;
    final JsonMap patch;
    final JsonMap? local;
    if (next == null) {
      if (current == null) return false; // already gone
      (kind, patch, local) = (MutationKind.delete, const {}, null);
    } else {
      final before = current ?? const <String, Object?>{};
      final fields = diffFields(before, next);
      if (current != null && fields.isEmpty) return false; // nothing changed
      (kind, patch, local) = (
        MutationKind.put,
        fields,
        applyPatch(before, fields),
      );
    }

    final now = _now().millisecondsSinceEpoch;
    await db
        .into(db.records)
        .insertOnConflictUpdate(
          RecordsCompanion.insert(
            collection: collection,
            id: id,
            data: Value(local == null ? null : jsonEncode(local)),
            deleted: Value(local == null),
            base: Value(existing?.base),
            serverVersion: Value(existing?.serverVersion),
            pending: Value((existing?.pending ?? 0) + 1),
            conflict: Value(existing?.conflict),
            resyncMark: Value(existing?.resyncMark),
            updatedAt: now,
          ),
        );
    await _enqueue(collection, id, kind, patch, now);
    return true;
  });

  /// Clears the record's conflict, leaving its data as it is.
  Future<void> dismissConflict(String collection, String id) =>
      (db.update(db.records)
            ..where((r) => r.collection.equals(collection) & r.id.equals(id)))
          .write(const RecordsCompanion(conflict: Value(null)));

  Future<void> _enqueue(
    String collection,
    String id,
    MutationKind kind,
    JsonMap patch,
    int now,
  ) => db
      .into(db.outbox)
      .insert(
        OutboxCompanion.insert(
          mutationId: _newMutationId(),
          collection: collection,
          recordId: id,
          kind: kind,
          patch: jsonEncode(patch),
          createdAt: now,
        ),
      );

  // Push.

  /// The oldest [limit] outbox entries as mutations, in the order they were made.
  ///
  /// The first entry for a record names the server version its edits build on; each
  /// later one follows the entry before it, because the client can't know the
  /// version the server will give that one.
  Future<List<Mutation>> nextBatch(int limit) => db.transaction(() async {
    final query =
        db.select(db.outbox).join([
            leftOuterJoin(
              db.records,
              db.records.collection.equalsExp(db.outbox.collection) &
                  db.records.id.equalsExp(db.outbox.recordId),
            ),
          ])
          ..orderBy([OrderingTerm.asc(db.outbox.seq)])
          ..limit(limit);
    final last = <(String, String), String>{};
    return [
      for (final r in await query.get())
        _toMutation(
          r.readTable(db.outbox),
          r.readTableOrNull(db.records),
          last,
        ),
    ];
  });

  Mutation _toMutation(
    OutboxRow e,
    RecordRow? record,
    Map<(String, String), String> last,
  ) {
    final key = (e.collection, e.recordId);
    final previous = last[key];
    last[key] = e.mutationId;
    return Mutation(
      id: e.mutationId,
      collection: e.collection,
      recordId: e.recordId,
      kind: e.kind,
      patch: _decode(e.patch) ?? const {},
      baseVersion: previous == null ? record?.serverVersion : null,
      follows: previous,
    );
  }

  /// Applies the server's answers to a push. A result for an entry that is no
  /// longer in the outbox (answered already, or dropped by a conflict) is ignored.
  Future<PushOutcome> applyPushResults(
    List<MutationResult> results,
    ConflictStrategy Function(String collection) strategyFor,
  ) => db.transaction(() async {
    var acknowledged = 0, conflicts = 0;
    for (final result in results) {
      final entry =
          await (db.select(db.outbox)
                ..where((o) => o.mutationId.equals(result.mutationId)))
              .getSingleOrNull();
      if (entry == null) continue;
      final record = (await row(entry.collection, entry.recordId))!;
      switch (result) {
        case Applied(:final version) || Duplicate(:final version):
          await _acknowledge(entry, record, version);
          acknowledged++;
        case Conflict(:final current):
          await _resolve(entry, record, current, strategyFor(entry.collection));
          conflicts++;
      }
    }
    return (acknowledged: acknowledged, conflicts: conflicts);
  });

  /// The server applied [entry]: its copy is now the old base plus the edit.
  Future<void> _acknowledge(
    OutboxRow entry,
    RecordRow record,
    int version,
  ) async {
    final base = entry.kind == MutationKind.delete
        ? null
        : applyPatch(
            _decode(record.base) ?? const {},
            _decode(entry.patch) ?? const {},
          );
    await _updateRow(
      record,
      RecordsCompanion(
        base: Value(base == null ? null : jsonEncode(base)),
        serverVersion: Value(version),
        pending: Value(record.pending - 1),
      ),
    );
    await (db.delete(db.outbox)..where((o) => o.seq.equals(entry.seq))).go();
  }

  /// The record changed on the server. Every queued edit for it is dropped (none was
  /// applied: the rest follow this one), and the strategy's result is queued instead.
  Future<void> _resolve(
    OutboxRow entry,
    RecordRow record,
    ServerRecord? current,
    ConflictStrategy strategy,
  ) async {
    await (db.delete(db.outbox)..where(
          (o) =>
              o.collection.equals(entry.collection) &
              o.recordId.equals(entry.recordId),
        ))
        .go();
    final resolution = resolveConflict(
      strategy: strategy,
      base: _decode(record.base),
      local: record.deleted ? null : _decode(record.data),
      server: current,
    );
    final previous = record.conflict == null
        ? null
        : ConflictInfo.fromJson(_decode(record.conflict)!);
    final conflict = switch ((previous, resolution.lost)) {
      (final p?, final l?) => p.combine(l),
      (final p, final l) => l ?? p,
    };
    final local = resolution.local;
    final push = resolution.push;
    await _updateRow(
      record,
      RecordsCompanion(
        data: Value(local == null ? null : jsonEncode(local)),
        deleted: Value(local == null),
        base: Value(current?.data == null ? null : jsonEncode(current!.data)),
        serverVersion: Value(current?.version),
        pending: Value(push == null ? 0 : 1),
        conflict: Value(
          conflict == null ? null : jsonEncode(conflict.toJson()),
        ),
      ),
    );
    if (push != null) {
      await _enqueue(
        entry.collection,
        entry.recordId,
        push,
        resolution.patch,
        _now().millisecondsSinceEpoch,
      );
    }
  }

  // Pull.

  /// The cursor the next pull starts after.
  Future<int> cursor() async => int.parse(await _meta(_cursorKey) ?? '0');

  /// Applies one pulled page and moves the cursor past it, in one transaction.
  ///
  /// A record with queued edits is left alone: pushing them will meet the server's
  /// copy as a conflict, which settles it with the strategy. A resync answer starts
  /// a full pull; when its last page lands, synced records it didn't return are
  /// removed, since their tombstones were pruned before this device saw them.
  Future<void> applyPull(PullResponse page) => db.transaction(() async {
    if (page.resync) {
      final mark = int.parse(await _meta(_resyncKey) ?? '0') + 1;
      await _setMeta(_resyncKey, '$mark');
      await _setMeta('${_resyncKey}_active', '1');
      await _setMeta(_cursorKey, '${page.cursor}');
      return;
    }
    final resyncing = await _meta('${_resyncKey}_active') == '1';
    final mark = resyncing ? int.parse((await _meta(_resyncKey))!) : null;

    for (final change in page.changes) {
      final existing = await row(change.collection, change.id);
      if (existing != null) {
        if (mark != null) {
          await _updateRow(existing, RecordsCompanion(resyncMark: Value(mark)));
        }
        final known = existing.serverVersion ?? -1;
        if (existing.pending > 0 || change.version <= known) continue;
      }
      final json = change.data == null ? null : jsonEncode(change.data);
      await db
          .into(db.records)
          .insertOnConflictUpdate(
            RecordsCompanion.insert(
              collection: change.collection,
              id: change.id,
              data: Value(json),
              deleted: Value(change.deleted),
              base: Value(json),
              serverVersion: Value(change.version),
              pending: const Value(0),
              conflict: Value(existing?.conflict),
              resyncMark: Value(mark ?? existing?.resyncMark),
              updatedAt: _now().millisecondsSinceEpoch,
            ),
          );
    }
    await _setMeta(_cursorKey, '${page.cursor}');

    if (mark != null && !page.hasMore) {
      await (db.delete(db.records)..where(
            (r) =>
                r.pending.equals(0) &
                r.serverVersion.isNotNull() &
                r.conflict.isNull() &
                (r.resyncMark.isNull() | r.resyncMark.equals(mark).not()),
          ))
          .go();
      await _setMeta('${_resyncKey}_active', '0');
    }
  });

  // Helpers.

  Future<void> _updateRow(RecordRow record, RecordsCompanion changes) =>
      (db.update(db.records)..where(
            (r) =>
                r.collection.equals(record.collection) & r.id.equals(record.id),
          ))
          .write(changes);

  Future<String?> _meta(String key) async => (await (db.select(
    db.meta,
  )..where((m) => m.key.equals(key))).getSingleOrNull())?.value;

  Future<void> _setMeta(String key, String value) => db
      .into(db.meta)
      .insertOnConflictUpdate(MetaCompanion.insert(key: key, value: value));

  static JsonMap? _decode(String? json) =>
      json == null ? null : jsonDecode(json) as JsonMap;
}
