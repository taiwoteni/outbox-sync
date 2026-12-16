/// The wire format shared by `outbox_sync` and its reference server.
///
/// A client pushes [Mutation]s and gets one [MutationResult] for each. It pulls
/// [ServerRecord]s changed since a cursor, a page at a time. Versions come from the
/// server's global sequence; device clocks are never part of the protocol.
library;

export 'src/json.dart';
export 'src/mutation.dart';
export 'src/pull.dart';
export 'src/push.dart';
export 'src/server_record.dart';
