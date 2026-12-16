import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show QueryExecutor;
import 'package:outbox_sync_protocol/outbox_sync_protocol.dart';

import 'collection.dart';
import 'resolve.dart';
import 'scheduler.dart';
import 'store/database.dart';
import 'store/local_store.dart';
import 'synced.dart';
import 'transport.dart';

/// What one [OutboxSync.syncNow] did.
typedef SyncReport = ({int pushed, int conflicts, int pulled});

/// Offline-first sync. Reads and writes go to a local database; [syncNow] pushes the
/// outbox to the server, then pulls what changed there.
final class OutboxSync {
  OutboxSync._(this._store, this._transport, this._collections, this._now);

  /// Opens the store on [executor]. Each collection the app uses must be listed.
  ///
  /// [transport] may be left out for a store that only works locally, such as in a
  /// test; [syncNow] then throws.
  factory OutboxSync.open({
    required QueryExecutor executor,
    required List<SyncCollection<Object?>> collections,
    SyncTransport? transport,
    DateTime Function()? now,
  }) {
    final names = <String, SyncCollection<Object?>>{};
    for (final c in collections) {
      if (names.containsKey(c.name)) {
        throw ArgumentError.value(c.name, 'collections', 'listed twice');
      }
      names[c.name] = c;
    }
    return OutboxSync._(
      LocalStore(SyncDatabase(executor), now: now),
      transport,
      names,
      now ?? DateTime.now,
    );
  }

  final LocalStore _store;
  final SyncTransport? _transport;
  final Map<String, SyncCollection<Object?>> _collections;
  final DateTime Function() _now;
  Future<void> _running = Future.value();
  SyncScheduler? _scheduler;
  final _statuses = StreamController<SyncStatus>.broadcast();
  StreamSubscription<SyncStatus>? _forwarding;

  /// The most mutations sent in one push.
  static const pushBatchSize = 500;

  /// The most changes asked for in one pull.
  static const pullPageSize = 500;

  /// The most push rounds in one sync. Conflicts queue new edits, so a record that
  /// keeps changing on the server could otherwise keep one sync going.
  static const maxPushRounds = 1000;

  /// The typed view of [collection].
  CollectionStore<T> collection<T>(SyncCollection<T> collection) {
    if (!_collections.containsKey(collection.name)) {
      throw ArgumentError.value(
        collection.name,
        'collection',
        'not listed in OutboxSync.open',
      );
    }
    return CollectionStore._(_store, collection);
  }

  /// The number of edits waiting for the server, as it changes.
  Stream<int> watchPendingCount() => _store.watchPendingCount();

  /// Starts syncing in the background: soon after local writes, at once on
  /// [setOnline] (true) and [resumed], every [SyncPolicy.interval] otherwise, and
  /// with growing waits after a failure. Needs a transport.
  void start({SyncPolicy policy = const SyncPolicy()}) {
    if (_transport == null) {
      throw StateError('OutboxSync was opened without a transport');
    }
    if (_scheduler != null) return;
    final scheduler = _scheduler = SyncScheduler(
      syncNow,
      policy: policy,
      now: _now,
    );
    _store.onWrite = scheduler.wrote;
    _forwarding = scheduler.statuses.listen(_statuses.add);
    scheduler.start();
  }

  /// Stops background syncing, waiting for a running sync to finish.
  Future<void> stop() async {
    final scheduler = _scheduler;
    if (scheduler == null) return;
    _scheduler = null;
    _store.onWrite = null;
    await scheduler.dispose();
    await _forwarding?.cancel();
    _statuses.add(scheduler.status);
  }

  /// Tells the background sync whether the device is online, as the app's
  /// connectivity source reports it. While offline nothing is attempted.
  void setOnline(bool online) => _scheduler?.setOnline(online);

  /// Tells the background sync the app came back to the foreground.
  void resumed() => _scheduler?.resumed();

  /// The background sync's status.
  SyncStatus get status =>
      _scheduler?.status ?? const SyncStatus(activity: SyncActivity.stopped);

  /// The background sync's status as it changes.
  Stream<SyncStatus> watchStatus() => _statuses.stream;

  /// Pushes every queued edit, settling conflicts on the way, then pulls every
  /// change since the last pull. Calls made while one runs wait their turn.
  Future<SyncReport> syncNow() {
    final transport = _transport;
    if (transport == null) {
      return Future.error(
        StateError('OutboxSync was opened without a transport'),
      );
    }
    final run = _running.then((_) => _sync(transport));
    _running = run.then((_) {}, onError: (_) {});
    return run;
  }

  Future<SyncReport> _sync(SyncTransport transport) async {
    var pushed = 0, conflicts = 0, pulled = 0;
    for (var round = 0; round < maxPushRounds; round++) {
      final batch = await _store.nextBatch(pushBatchSize);
      if (batch.isEmpty) break;
      final response = await transport.push(PushRequest(batch));
      _checkResults(batch, response.results);
      final outcome = await _store.applyPushResults(
        response.results,
        _strategyFor,
      );
      pushed += outcome.acknowledged;
      conflicts += outcome.conflicts;
    }

    var cursor = await _store.cursor();
    while (true) {
      final page = await transport.pull(cursor: cursor, limit: pullPageSize);
      await _store.applyPull(page);
      pulled += page.changes.length;
      if (!page.hasMore) break;
      final next = await _store.cursor();
      if (next == cursor && !page.resync) {
        throw const ProtocolException(
          'a pull page with more to come did not move the cursor',
        );
      }
      cursor = next;
    }
    return (pushed: pushed, conflicts: conflicts, pulled: pulled);
  }

  static void _checkResults(List<Mutation> sent, List<MutationResult> results) {
    if (results.length != sent.length) {
      throw ProtocolException(
        'sent ${sent.length} mutations, got ${results.length} results',
      );
    }
    for (var i = 0; i < sent.length; i++) {
      if (results[i].mutationId != sent[i].id) {
        throw ProtocolException(
          'result $i is for ${results[i].mutationId}, not ${sent[i].id}',
        );
      }
    }
  }

  ConflictStrategy _strategyFor(String name) =>
      _collections[name]?.strategy ?? ConflictStrategy.fieldMerge;

  /// Stops background syncing and closes the database. Waits for a running sync
  /// first.
  Future<void> close() async {
    await stop();
    await _running;
    await _statuses.close();
    await _store.db.close();
  }
}

/// One collection's records: read and write them locally, watch them change.
final class CollectionStore<T> {
  CollectionStore._(this._store, this._collection);

  final LocalStore _store;
  final SyncCollection<T> _collection;

  String get _name => _collection.name;

  /// The record with [id], or null if this device has never seen it.
  Future<Synced<T>?> get(String id) async {
    final row = await _store.row(_name, id);
    return row == null ? null : _view(row);
  }

  /// The record with [id] as it changes.
  Stream<Synced<T>?> watch(String id) =>
      _store.watchRow(_name, id).map((row) => row == null ? null : _view(row));

  /// Every live record, by id, as they change.
  Stream<List<Synced<T>>> watchAll() => _store
      .watchCollection(_name)
      .map((rows) => [for (final r in rows) _view(r)]);

  /// Records with a conflict to look at, deleted ones included.
  Stream<List<Synced<T>>> watchConflicts() => _store
      .watchConflicts(_name)
      .map((rows) => [for (final r in rows) _view(r)]);

  /// Creates or replaces the record. Only the fields that changed are sent.
  Future<void> put(String id, T value) =>
      _store.write(_name, id, (_) => _collection.toJson(value));

  /// Changes the live record with [id]. Throws a [StateError] if there is none.
  Future<void> update(String id, T Function(T current) change) =>
      _store.write(_name, id, (current) {
        if (current == null) throw StateError('no record $_name/$id to update');
        return _collection.toJson(change(_collection.fromJson(current)));
      });

  /// Deletes the record. Does nothing if it is already gone.
  Future<void> delete(String id) => _store.write(_name, id, (_) => null);

  /// Forgets the record's conflict and keeps the data as it is.
  Future<void> dismissConflict(String id) => _store.dismissConflict(_name, id);

  /// Puts the local values a conflict overruled back, as a new edit, and clears the
  /// conflict. A record the server deleted is created again.
  Future<void> restoreConflict(String id) async {
    final row = await _store.row(_name, id);
    final raw = row?.conflict;
    if (raw == null) return;
    final conflict = ConflictInfo.fromJson(jsonDecode(raw) as JsonMap);
    await _store.write(
      _name,
      id,
      (current) => applyPatch(current ?? const {}, conflict.values),
    );
    await _store.dismissConflict(_name, id);
  }

  Synced<T> _view(RecordRow row) {
    final data = row.deleted || row.data == null
        ? null
        : jsonDecode(row.data!) as JsonMap;
    final conflict = row.conflict == null
        ? null
        : ConflictInfo.fromJson(jsonDecode(row.conflict!) as JsonMap);
    return Synced(
      id: row.id,
      value: data == null ? null : _collection.fromJson(data),
      state: conflict != null
          ? SyncState.conflicted
          : row.pending > 0
          ? SyncState.pending
          : SyncState.synced,
      pendingEdits: row.pending,
      conflict: conflict,
      updatedAt: DateTime.fromMillisecondsSinceEpoch(row.updatedAt),
    );
  }
}
