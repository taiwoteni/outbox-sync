/// Helpers for testing an app's sync: an in-memory server with the reference
/// server's rules, and a transport to it.
///
/// ```dart
/// final server = MemorySyncServer();
/// final phone = OutboxSync.open(executor: NativeDatabase.memory(), collections: [tasks], transport: server.transport);
/// ```
library;

export 'src/testing/memory_server.dart';
