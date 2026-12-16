/// Offline-first sync for Dart and Flutter.
///
/// Reads and writes go to a local drift database. Each write also lands in an
/// outbox, which [OutboxSync.syncNow] pushes to the server in order before pulling
/// what changed there. Conflicts are settled per collection, by
/// [ConflictStrategy.lastWriteWins] or [ConflictStrategy.fieldMerge].
library;

export 'package:outbox_sync_protocol/outbox_sync_protocol.dart' show JsonMap;

export 'src/backoff.dart';
export 'src/collection.dart';
export 'src/http_transport.dart';
export 'src/ids.dart';
export 'src/outbox_sync.dart';
export 'src/resolve.dart' show ConflictInfo, ConflictStrategy;
export 'src/scheduler.dart';
export 'src/synced.dart';
export 'src/transport.dart';
