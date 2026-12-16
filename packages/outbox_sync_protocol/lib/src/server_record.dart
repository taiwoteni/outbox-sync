import 'json.dart';

/// A record as the server holds it: its latest data, or a tombstone.
final class ServerRecord {
  /// Creates a record. A tombstone has [deleted] set and no [data].
  const ServerRecord({
    required this.collection,
    required this.id,
    required this.version,
    this.data,
    this.deleted = false,
  }) : assert(
         deleted == (data == null),
         'a tombstone has no data, a live record has some',
       );

  /// Decodes a record, or throws a [FormatException].
  factory ServerRecord.fromJson(JsonMap json) {
    final deleted = json['deleted'] == true;
    return ServerRecord(
      collection: field<String>(json, 'collection'),
      id: field<String>(json, 'id'),
      version: field<int>(json, 'version'),
      data: deleted ? null : objectField(json, 'data'),
      deleted: deleted,
    );
  }

  /// The collection the record belongs to.
  final String collection;

  /// The record's id within [collection].
  final String id;

  /// The server's sequence number when this record last changed. It only grows, and
  /// it is the pull cursor's unit.
  final int version;

  /// The record's fields, or null for a tombstone.
  final JsonMap? data;

  /// Whether the record has been deleted.
  final bool deleted;

  /// Encodes this record.
  JsonMap toJson() => {
    'collection': collection,
    'id': id,
    'version': version,
    if (deleted) 'deleted': true else 'data': data,
  };

  @override
  String toString() =>
      'ServerRecord($collection/$id v$version${deleted ? ', deleted' : ''})';
}
