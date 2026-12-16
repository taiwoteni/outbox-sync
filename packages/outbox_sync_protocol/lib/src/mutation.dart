import 'json.dart';

/// What a mutation does to its record.
enum MutationKind {
  /// Sets the fields in [Mutation.patch], creating the record if it doesn't exist.
  put,

  /// Turns the record into a tombstone.
  delete,
}

/// One local edit, sent to the server in the order it was made.
///
/// The server applies it only if the record is still at the version the client last
/// saw: [baseVersion], or the version the mutation named in [follows] produced. That
/// check is what turns a concurrent edit into a conflict instead of a lost update.
final class Mutation {
  /// Creates a mutation. Give [follows] or [baseVersion], not both.
  Mutation({
    required this.id,
    required this.collection,
    required this.recordId,
    required this.kind,
    this.patch = const {},
    this.baseVersion,
    this.follows,
  }) {
    if (id.isEmpty || collection.isEmpty || recordId.isEmpty) {
      throw ArgumentError('id, collection and recordId must not be empty');
    }
    if (baseVersion != null && follows != null) {
      throw ArgumentError('give baseVersion or follows, not both');
    }
    if (kind == MutationKind.delete && patch.isNotEmpty) {
      throw ArgumentError('a delete carries no patch');
    }
  }

  /// Decodes a mutation, or throws a [FormatException].
  factory Mutation.fromJson(JsonMap json) {
    final kindName = field<String>(json, 'kind');
    final kind = MutationKind.values
        .where((k) => k.name == kindName)
        .firstOrNull;
    if (kind == null) throw FormatException('unknown kind "$kindName"');
    try {
      return Mutation(
        id: field<String>(json, 'id'),
        collection: field<String>(json, 'collection'),
        recordId: field<String>(json, 'recordId'),
        kind: kind,
        patch: json['patch'] == null ? const {} : objectField(json, 'patch'),
        baseVersion: json['baseVersion'] == null
            ? null
            : field<int>(json, 'baseVersion'),
        follows: json['follows'] == null
            ? null
            : field<String>(json, 'follows'),
      );
    } on ArgumentError catch (e) {
      throw FormatException(e.message.toString());
    }
  }

  /// Made by the client, unique per edit. Sending it twice applies it once.
  final String id;

  /// The collection the record belongs to.
  final String collection;

  /// The record's id within [collection].
  final String recordId;

  /// Whether this sets fields or deletes the record.
  final MutationKind kind;

  /// The fields to set. Empty for a delete.
  final JsonMap patch;

  /// The record version the client last saw, or null for a record it has never seen
  /// on the server.
  final int? baseVersion;

  /// The id of an earlier mutation of the same record that the server must apply
  /// first. This mutation then applies on top of the version that one produced.
  final String? follows;

  /// Encodes this mutation.
  JsonMap toJson() => {
    'id': id,
    'collection': collection,
    'recordId': recordId,
    'kind': kind.name,
    if (kind == MutationKind.put) 'patch': patch,
    if (baseVersion != null) 'baseVersion': baseVersion,
    if (follows != null) 'follows': follows,
  };

  @override
  String toString() =>
      'Mutation($id, ${kind.name} $collection/$recordId, '
      '${follows != null ? 'follows $follows' : 'base $baseVersion'})';
}
