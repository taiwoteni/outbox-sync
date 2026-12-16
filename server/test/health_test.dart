import 'dart:io';

import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:outbox_sync_server/server.dart';
import 'package:test/test.dart';

void main() {
  test('the health check sees a running server, over a real socket', () async {
    final server = await shelf_io.serve(
      buildHandler(MemorySyncStore()),
      InternetAddress.loopbackIPv4,
      0,
    );
    addTearDown(() => server.close(force: true));
    expect(await isLive(server.port), isTrue);
  });

  test('the health check fails when nothing is listening', () async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    expect(
      await isLive(port, timeout: const Duration(milliseconds: 500)),
      isFalse,
    );
  });
}
