import 'json.dart';
import 'mutation.dart';
import 'server_record.dart';

/// A batch of mutations, in the order the client made them.
final class PushRequest {
  /// Creates a request.
  const PushRequest(this.mutations);

  /// Decodes a request, or throws a [FormatException].
  factory PushRequest.fromJson(JsonMap json) => PushRequest([
    for (final m in objectListField(json, 'mutations')) Mutation.fromJson(m),
  ]);

  /// The mutations, oldest first.
  final List<Mutation> mutations;

  /// Encodes this request.
  JsonMap toJson() => {
    'mutations': [for (final m in mutations) m.toJson()],
  };
}

/// The server's answer to a push: one result per mutation, in the same order.
final class PushResponse {
  /// Creates a response.
  const PushResponse(this.results);

  /// Decodes a response, or throws a [FormatException].
  factory PushResponse.fromJson(JsonMap json) => PushResponse([
    for (final r in objectListField(json, 'results'))
      MutationResult.fromJson(r),
  ]);

  /// The results, in the order of the request's mutations.
  final List<MutationResult> results;

  /// Encodes this response.
  JsonMap toJson() => {
    'results': [for (final r in results) r.toJson()],
  };
}

/// What the server did with one mutation.
sealed class MutationResult {
  const MutationResult(this.mutationId);

  /// Decodes a result, or throws a [FormatException].
  factory MutationResult.fromJson(JsonMap json) {
    final id = field<String>(json, 'mutationId');
    return switch (field<String>(json, 'status')) {
      'applied' => Applied(id, version: field<int>(json, 'version')),
      'duplicate' => Duplicate(id, version: field<int>(json, 'version')),
      'conflict' => Conflict(
        id,
        current: json['current'] == null
            ? null
            : ServerRecord.fromJson(objectField(json, 'current')),
      ),
      final other => throw FormatException('unknown status "$other"'),
    };
  }

  /// The mutation this result is for.
  final String mutationId;

  /// Encodes this result.
  JsonMap toJson();
}

/// The server applied the mutation, and the record is now at [version].
final class Applied extends MutationResult {
  /// Creates the result.
  const Applied(super.mutationId, {required this.version});

  /// The record's version after this mutation.
  final int version;

  @override
  JsonMap toJson() => {
    'mutationId': mutationId,
    'status': 'applied',
    'version': version,
  };

  @override
  String toString() => 'Applied($mutationId, v$version)';
}

/// The server had already applied this mutation; [version] is what it produced then.
/// The client lost the first answer, and this one replaces it.
final class Duplicate extends MutationResult {
  /// Creates the result.
  const Duplicate(super.mutationId, {required this.version});

  /// The record's version after this mutation, the first time it was applied.
  final int version;

  @override
  JsonMap toJson() => {
    'mutationId': mutationId,
    'status': 'duplicate',
    'version': version,
  };

  @override
  String toString() => 'Duplicate($mutationId, v$version)';
}

/// The record changed since the client last saw it, so the server applied nothing.
/// The client resolves the conflict against [current] and pushes the result.
final class Conflict extends MutationResult {
  /// Creates the result.
  const Conflict(super.mutationId, {required this.current});

  /// The record as the server holds it now, or null if the server has no such record
  /// (it never existed there, or its tombstone has been pruned).
  final ServerRecord? current;

  @override
  JsonMap toJson() => {
    'mutationId': mutationId,
    'status': 'conflict',
    'current': current?.toJson(),
  };

  @override
  String toString() => 'Conflict($mutationId, current: $current)';
}
