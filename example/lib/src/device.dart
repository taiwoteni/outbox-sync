import 'package:drift/drift.dart' show QueryExecutor;
import 'package:outbox_sync/outbox_sync.dart';
import 'package:outbox_sync_protocol/outbox_sync_protocol.dart';

import 'task.dart';

/// The demo's network switch: while it's off, every request fails as it would with
/// no connection.
final class NetworkSwitch implements SyncTransport {
  /// Wraps [inner].
  NetworkSwitch(this.inner);

  /// The transport used while the switch is on.
  final SyncTransport inner;

  /// Whether requests go through.
  bool on = true;

  @override
  Future<PushResponse> push(PushRequest request) =>
      on ? inner.push(request) : _offline();

  @override
  Future<PullResponse> pull({required int cursor, required int limit}) =>
      on ? inner.pull(cursor: cursor, limit: limit) : _offline();

  static Future<T> _offline<T>() => Future.error(const OfflineException());
}

/// The switch is off.
final class OfflineException implements Exception {
  /// Creates the exception.
  const OfflineException();

  @override
  String toString() => 'offline';
}

/// One simulated device: its own local database, outbox and network switch.
final class DemoDevice {
  /// Opens a device on [executor] that syncs through [transport].
  DemoDevice({
    required this.name,
    required QueryExecutor executor,
    required SyncTransport transport,
  }) : network = NetworkSwitch(transport) {
    sync = OutboxSync.open(
      executor: executor,
      collections: [tasks],
      transport: network,
    );
    store = sync.collection(tasks);
  }

  /// Shown above the device's list.
  final String name;

  /// The switch between this device and the server.
  final NetworkSwitch network;

  /// The device's sync.
  late final OutboxSync sync;

  /// The device's tasks.
  late final CollectionStore<Task> store;

  /// Whether the device is online.
  bool get online => network.on;

  /// Turns the network on or off, and tells the background sync.
  set online(bool value) {
    network.on = value;
    sync.setOnline(value);
  }

  /// Starts background sync with quick timings, so a change shows on the other
  /// device within a couple of seconds.
  void start() => sync.start(
    policy: const SyncPolicy(
      debounce: Duration(milliseconds: 300),
      interval: Duration(seconds: 2),
      backoff: Backoff(
        base: Duration(milliseconds: 500),
        max: Duration(seconds: 5),
      ),
    ),
  );

  /// Stops syncing and closes the database.
  Future<void> close() => sync.close();
}
