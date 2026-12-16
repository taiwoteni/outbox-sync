import 'package:outbox_sync_protocol/outbox_sync_protocol.dart';

/// How the client reaches the server. Throw on any failure to reach it, or on an
/// answer that isn't a protocol response; the sync loop retries later.
abstract interface class SyncTransport {
  /// Sends a batch of mutations and returns one result for each.
  Future<PushResponse> push(PushRequest request);

  /// Fetches up to [limit] changes made after [cursor].
  Future<PullResponse> pull({required int cursor, required int limit});
}

/// The server answered, but not with what the protocol promises.
final class ProtocolException implements Exception {
  /// Creates the exception.
  const ProtocolException(this.message);

  /// What was wrong.
  final String message;

  @override
  String toString() => 'ProtocolException: $message';
}
