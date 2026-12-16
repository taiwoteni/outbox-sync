import 'dart:async';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:outbox_sync_server/server.dart';

/// `server` serves on PORT (default 8080). `server healthcheck` exits 0 if a server on PORT is live.
Future<void> main(List<String> args) async {
  final port = int.tryParse(Platform.environment['PORT'] ?? '8080');
  if (port == null || port < 1 || port > 65535) {
    stderr.writeln('PORT must be a number from 1 to 65535');
    exit(64);
  }

  if (args.firstOrNull == 'healthcheck') {
    exit(await isLive(port) ? 0 : 1);
  }

  final handler = const Pipeline()
      .addMiddleware(logRequests())
      .addHandler(buildHandler(MemorySyncStore()));
  final server = await shelf_io.serve(handler, InternetAddress.anyIPv4, port);
  stdout.writeln('listening on port ${server.port}');

  // Stop cleanly on Ctrl-C and on `docker stop`.
  await Future.any([
    ProcessSignal.sigint.watch().first,
    ProcessSignal.sigterm.watch().first,
  ]);
  await server.close();
  stdout.writeln('stopped');
}
