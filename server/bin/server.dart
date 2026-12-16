import 'dart:async';
import 'dart:io';

import 'package:outbox_sync_server/server.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

/// `server` serves on PORT (default 8080), storing records in DATABASE_URL, or in
/// memory if that is unset. `server healthcheck` exits 0 if a server on PORT is live.
///
/// TOMBSTONE_RETENTION_HOURS (default 720, 30 days) is how long deletes are kept for
/// clients to pull, and mutation ids for deduplication. Older ones are pruned hourly.
Future<void> main(List<String> args) async {
  final env = Platform.environment;
  final port = int.tryParse(env['PORT'] ?? '8080');
  if (port == null || port < 1 || port > 65535) {
    _exit('PORT must be a number from 1 to 65535');
  }
  if (args.firstOrNull == 'healthcheck') {
    exit(await isLive(port) ? 0 : 1);
  }
  final retentionHours = int.tryParse(
    env['TOMBSTONE_RETENTION_HOURS'] ?? '720',
  );
  if (retentionHours == null || retentionHours < 1) {
    _exit('TOMBSTONE_RETENTION_HOURS must be a whole number, 1 or more');
  }

  final SyncStore store;
  Timer? pruning;
  final url = env['DATABASE_URL'];
  if (url == null || url.isEmpty) {
    stdout.writeln(
      'DATABASE_URL is unset: records are kept in memory and lost on restart',
    );
    store = MemorySyncStore();
  } else {
    final postgres = await _connect(url);
    store = postgres;
    final retention = Duration(hours: retentionHours);
    Future<void> prune() async {
      try {
        final gone = await postgres.prune(retention);
        if (gone > 0) {
          stdout.writeln(
            'pruned $gone tombstones older than $retentionHours h',
          );
        }
      } on Object catch (e) {
        stderr.writeln('pruning failed, will try again next hour: $e');
      }
    }

    unawaited(prune());
    pruning = Timer.periodic(const Duration(hours: 1), (_) => prune());
  }

  final handler = const Pipeline()
      .addMiddleware(logRequests())
      .addHandler(buildHandler(store));
  final server = await shelf_io.serve(handler, InternetAddress.anyIPv4, port);
  stdout.writeln('listening on port ${server.port}');

  // Stop cleanly on Ctrl-C and on `docker stop`.
  await Future.any([
    ProcessSignal.sigint.watch().first,
    ProcessSignal.sigterm.watch().first,
  ]);
  pruning?.cancel();
  await server.close();
  if (store is PostgresSyncStore) await store.close();
  stdout.writeln('stopped');
}

/// Postgres may still be starting: try for about 30 seconds.
Future<PostgresSyncStore> _connect(String url) async {
  for (var attempt = 1; ; attempt++) {
    try {
      return await PostgresSyncStore.open(url);
    } on Object catch (e) {
      if (attempt == 15) rethrow;
      stderr.writeln('database not ready ($e), retrying');
      await Future<void>.delayed(const Duration(seconds: 2));
    }
  }
}

Never _exit(String message) {
  stderr.writeln(message);
  exit(64);
}
