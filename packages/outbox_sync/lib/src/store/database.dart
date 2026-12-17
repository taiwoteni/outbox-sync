import 'package:drift/drift.dart';
import 'package:outbox_sync_protocol/outbox_sync_protocol.dart';

part 'database.g.dart';

/// One row per record: the local view the app reads, and the last copy the server
/// confirmed, which a field merge needs as its common base.
@DataClassName('RecordRow')
@TableIndex(
  name: 'outbox_sync_records_by_collection',
  columns: {#collection, #deleted},
)
class Records extends Table {
  @override
  String get tableName => 'outbox_sync_records';

  /// The collection's name, as in `SyncCollection.name`.
  TextColumn get collection => text()();

  /// The record's id, unique within its collection.
  TextColumn get id => text()();

  /// The record as the app sees it, as JSON: the server's copy plus pending edits.
  /// Null when [deleted].
  TextColumn get data => text().nullable()();

  /// Whether the app has deleted the record, or a delete reached it from the server.
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();

  /// The server's copy at [serverVersion], as JSON. Null if the server has never
  /// confirmed the record, or holds a tombstone.
  TextColumn get base => text().nullable()();

  /// The server version the pending edits build on. Null for a record the server has
  /// never confirmed.
  IntColumn get serverVersion => integer().nullable()();

  /// How many outbox entries this record has.
  IntColumn get pending => integer().withDefault(const Constant(0))();

  /// What a conflict took from the local edits, as JSON, until the app dismisses it.
  TextColumn get conflict => text().nullable()();

  /// Set to the current full-resync number each time a resync pull returns the record,
  /// so the records it didn't return can be found and removed at the end.
  IntColumn get resyncMark => integer().nullable()();

  /// When the record last changed on this device, in milliseconds since the epoch.
  /// For display only: ordering never uses device clocks.
  IntColumn get updatedAt => integer()();

  @override
  Set<Column> get primaryKey => {collection, id};
}

/// The outbox: every local edit, in the order it was made, until the server answers.
@DataClassName('OutboxRow')
@TableIndex(
  name: 'outbox_sync_outbox_by_record',
  columns: {#collection, #recordId},
)
class Outbox extends Table {
  @override
  String get tableName => 'outbox_sync_outbox';

  /// The order edits were made in, across all records.
  IntColumn get seq => integer().autoIncrement()();

  /// The client-made id the server deduplicates on.
  TextColumn get mutationId => text().unique()();

  /// The collection of the record edited.
  TextColumn get collection => text()();

  /// The id of the record edited.
  TextColumn get recordId => text()();

  /// Whether the edit sets fields or deletes the record.
  TextColumn get kind => textEnum<MutationKind>()();

  /// The fields this edit set, as JSON. `{}` for a delete.
  TextColumn get patch => text()();

  /// When the edit was made, in milliseconds since the epoch. For display only.
  IntColumn get createdAt => integer()();
}

/// Small named values: the pull cursor, and the full-resync marker.
@DataClassName('MetaRow')
class Meta extends Table {
  @override
  String get tableName => 'outbox_sync_meta';

  /// The value's name.
  TextColumn get key => text()();

  /// The value, as text.
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

/// The package's own database. The app supplies where it lives, through a
/// [QueryExecutor]; the tables inside belong to the package.
@DriftDatabase(tables: [Records, Outbox, Meta])
final class SyncDatabase extends _$SyncDatabase {
  /// Opens the database on [executor].
  SyncDatabase(super.executor);

  @override
  int get schemaVersion => 1;
}
