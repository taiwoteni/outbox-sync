import 'dart:io';

/// Asks a running server whether it is live. The container's health check runs
/// the binary with `healthcheck`, because the runtime image has no curl or shell.
Future<bool> isLive(
  int port, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final request = await client
        .get(InternetAddress.loopbackIPv4.address, port, '/health/live')
        .timeout(timeout);
    final response = await request.close().timeout(timeout);
    await response.drain<void>();
    return response.statusCode == HttpStatus.ok;
  } on Object {
    return false;
  } finally {
    client.close(force: true);
  }
}
