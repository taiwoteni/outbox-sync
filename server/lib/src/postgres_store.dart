import 'package:outbox_sync_protocol/outbox_sync_protocol.dart';
import 'package:postgres/postgres.dart';

import 'sync_store.dart';

/// The tables, made idempotently at startup.
const _schema = [
  'create sequence if not exists sync_version',
  '''
  create table if not exists sync_records (
    collection text not null,
    id text not null,
    version bigint not null,
    data jsonb,
    deleted boolean not null default false,
    changed_at timestamptz not null default now(),
    primary key (collection, id),
    check (deleted = (data is null))
  )''',
  'create unique index if not exists sync_records_by_version on sync_records (version)',
  'create index if not exists sync_records_tombstones on sync_records (changed_at) where deleted',
  '''
  create table if not exists sync_applied (
    mutation_id text primary key,
    version bigint not null,
    applied_at timestamptz not null default now()
  )''',
  'create index if not exists sync_applied_by_age on sync_applied (applied_at)',
  '''
  create table if not exists sync_state (
    id int primary key check (id = 1),
    prune_horizon bigint not null default 0
  )''',
  'insert into sync_state (id) values (1) on conflict do nothing',
];

/// Every write takes this lock for its whole transaction, so versions commit in the
/// order they were drawn. Without it a pull could see version 11 commit before 10,
/// move its cursor past 10, and never see it.
const _writeLock =
    "select pg_advisory_xact_lock(hashtext('outbox_sync.write'))";

/// The store on Postgres. Records live in one table keyed by collection and id,
/// with a version drawn from one global sequence.
final class PostgresSyncStore implements SyncStore {
  PostgresSyncStore._(this._db);

  /// Connects with [url] (`postgresql://user:password@host:port/db?sslmode=disable`)
  /// and makes the tables if they're missing.
  ///
  /// The pool holds up to [defaultConnections] connections unless the URL sets
  /// `max_connection_count`; the driver's own default is one.
  static Future<PostgresSyncStore> open(String url) async {
    final uri = Uri.parse(url);
    final pool = Pool<void>.withUrl(
      uri.queryParameters.containsKey('max_connection_count')
          ? url
          : uri
                .replace(
                  queryParameters: {
                    ...uri.queryParameters,
                    'max_connection_count': '$defaultConnections',
                  },
                )
                .toString(),
    );
    try {
      await pool.runTx((tx) async {
        await tx.execute(
          "select pg_advisory_xact_lock(hashtext('outbox_sync.schema'))",
        );
        for (final statement in _schema) {
          await tx.execute(statement);
        }
      });
    } on Object {
      await pool.close();
      rethrow;
    }
    return PostgresSyncStore._(pool);
  }

  final Pool<void> _db;

  /// Connections in the pool when the URL doesn't say.
  static const defaultConnections = 10;

  @override
  Future<PushResponse> push(PushRequest request) => _db.runTx((tx) async {
    await tx.execute(_writeLock);
    return PushResponse([
      for (final m in request.mutations) await _apply(tx, m),
    ]);
  });

  Future<MutationResult> _apply(TxSession tx, Mutation m) async {
    final previous = await _appliedVersion(tx, m.id);
    if (previous != null) return Duplicate(m.id, version: previous);

    final current = await _record(tx, m.collection, m.recordId);
    final int? expected;
    if (m.follows case final follows?) {
      expected = await _appliedVersion(tx, follows);
      // The mutation it follows was not applied, so this one can't be either.
      if (expected == null) return Conflict(m.id, current: current);
    } else {
      expected = m.baseVersion;
    }
    if (current?.version != expected) return Conflict(m.id, current: current);

    // A put on a tombstone starts a fresh record.
    final data = switch (m.kind) {
      MutationKind.put => applyPatch(current?.data ?? const {}, m.patch),
      MutationKind.delete => null,
    };
    final result = await tx.execute(
      Sql.named('''
        with v as (select nextval('sync_version') as version),
        saved as (
          insert into sync_records (collection, id, version, data, deleted, changed_at)
          select @collection, @id, v.version, @data:jsonb, @deleted, now() from v
          on conflict (collection, id) do update
            set version = excluded.version, data = excluded.data,
                deleted = excluded.deleted, changed_at = excluded.changed_at
          returning version
        )
        insert into sync_applied (mutation_id, version)
        select @mutation, version from saved
        returning version'''),
      parameters: {
        'collection': m.collection,
        'id': m.recordId,
        'data': data,
        'deleted': data == null,
        'mutation': m.id,
      },
    );
    return Applied(m.id, version: result.single[0]! as int);
  }

  Future<int?> _appliedVersion(TxSession tx, String mutationId) async {
    final rows = await tx.execute(
      Sql.named('select version from sync_applied where mutation_id = @id'),
      parameters: {'id': mutationId},
    );
    return rows.isEmpty ? null : rows.single[0]! as int;
  }

  Future<ServerRecord?> _record(
    TxSession tx,
    String collection,
    String id,
  ) async {
    final rows = await tx.execute(
      Sql.named(
        'select collection, id, version, data, deleted from sync_records '
        'where collection = @collection and id = @id',
      ),
      parameters: {'collection': collection, 'id': id},
    );
    return rows.isEmpty ? null : _toRecord(rows.single);
  }

  @override
  Future<PullResponse> pull({required int cursor, required int limit}) =>
      _db.runTx((tx) async {
        final horizon =
            (await tx.execute('select prune_horizon from sync_state'))
                    .single[0]!
                as int;
        // Cursor 0 has nothing to miss, so it never needs a resync.
        if (cursor != 0 && cursor < horizon) {
          return const PullResponse.resync(cursor: 0);
        }

        final rows = await tx.execute(
          Sql.named(
            'select collection, id, version, data, deleted from sync_records '
            'where version > @cursor order by version limit @limit',
          ),
          parameters: {'cursor': cursor, 'limit': limit + 1},
        );
        final page = [for (final row in rows.take(limit)) _toRecord(row)];
        return PullResponse(
          changes: page,
          cursor: page.isEmpty ? cursor : page.last.version,
          hasMore: rows.length > limit,
        );
      }, settings: TransactionSettings(accessMode: AccessMode.readOnly));

  /// Drops tombstones, and the mutation ids kept for deduplication, older than
  /// [retention] by the database's clock. Returns how many tombstones went.
  ///
  /// A client whose cursor is older than the newest dropped tombstone is told to
  /// resync. A client that resends a mutation older than [retention] gets a conflict
  /// instead of a duplicate, because its base version is long gone.
  Future<int> prune(Duration retention) => _db.runTx((tx) async {
    await tx.execute(_writeLock);
    final params = {
      'seconds': retention.inMicroseconds / Duration.microsecondsPerSecond,
    };
    final gone = await tx.execute(
      Sql.named('''
        with gone as (
          delete from sync_records
          where deleted and changed_at <= now() - make_interval(secs => @seconds)
          returning version
        )
        update sync_state
          set prune_horizon = greatest(prune_horizon, coalesce((select max(version) from gone), 0))
        returning (select count(*) from gone)'''),
      parameters: params,
    );
    await tx.execute(
      Sql.named(
        'delete from sync_applied where applied_at <= now() - make_interval(secs => @seconds)',
      ),
      parameters: params,
    );
    return gone.single[0]! as int;
  });

  /// Closes the connection pool.
  Future<void> close() => _db.close();

  static ServerRecord _toRecord(ResultRow row) {
    final deleted = row[4]! as bool;
    return ServerRecord(
      collection: row[0]! as String,
      id: row[1]! as String,
      version: row[2]! as int,
      data: deleted ? null : Map<String, Object?>.from(row[3]! as Map),
      deleted: deleted,
    );
  }
}
