import 'json.dart';
import 'server_record.dart';

/// One page of the records changed after a cursor, oldest change first.
final class PullResponse {
  /// Creates a page.
  const PullResponse({
    required this.changes,
    required this.cursor,
    required this.hasMore,
    this.resync = false,
  });

  /// The answer to a cursor older than the server's tombstone retention: the client
  /// may have missed deletes, so it must start again from cursor 0 and drop any
  /// synced record the full pull doesn't return.
  const PullResponse.resync({required this.cursor})
    : changes = const [],
      hasMore = true,
      resync = true;

  /// Decodes a page, or throws a [FormatException].
  factory PullResponse.fromJson(JsonMap json) => PullResponse(
    changes: [
      for (final c in objectListField(json, 'changes'))
        ServerRecord.fromJson(c),
    ],
    cursor: field<int>(json, 'cursor'),
    hasMore: field<bool>(json, 'hasMore'),
    resync: json['resync'] == true,
  );

  /// Records changed after the requested cursor, in version order.
  final List<ServerRecord> changes;

  /// The cursor for the next pull: the last change's version, or the requested
  /// cursor when there were no changes. After a resync answer, the cursor to restart
  /// from.
  final int cursor;

  /// Whether more changes follow this page.
  final bool hasMore;

  /// Whether the client must run a full resync; see [PullResponse.resync].
  final bool resync;

  /// Encodes this page.
  JsonMap toJson() => {
    'changes': [for (final c in changes) c.toJson()],
    'cursor': cursor,
    'hasMore': hasMore,
    if (resync) 'resync': true,
  };
}
