import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:outbox_sync/outbox_sync.dart';

import 'src/database.dart';
import 'src/demo_app.dart';
import 'src/device.dart';

/// Two devices, each with its own database, syncing through the reference server.
///
/// The server is SYNC_SERVER_URL if given (`--dart-define`). On the web it is
/// otherwise the page's own origin, where Compose's web server proxies to it; on
/// other platforms it is http://localhost:8080.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final server = _serverUrl();
  final devices = [
    for (final name in ['Phone', 'Laptop'])
      DemoDevice(
        name: name,
        executor: await openDeviceDatabase(),
        transport: HttpSyncTransport(server),
      ),
  ];
  for (final device in devices) {
    device.start();
  }
  runApp(DemoApp(devices: devices, serverLabel: server.toString()));
}

Uri _serverUrl() {
  const configured = String.fromEnvironment('SYNC_SERVER_URL');
  if (configured.isNotEmpty) return Uri.parse(configured);
  if (kIsWeb) {
    return Uri(
      scheme: Uri.base.scheme,
      host: Uri.base.host,
      port: Uri.base.port,
      path: '/',
    );
  }
  return Uri.parse('http://localhost:8080');
}
