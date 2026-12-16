import 'package:outbox_sync_protocol/outbox_sync_protocol.dart';

/// How a collection settles an edit that raced another device's edit.
///
/// Either way a delete beats an edit, from whichever side it came.
enum ConflictStrategy {
  /// The whole record from the last writer to reach the server wins. The local
  /// record is sent again on top of the server's version, replacing it.
  lastWriteWins,

  /// A three-way merge per field against the last copy both sides shared. Fields
  /// only one side changed keep that change. When both changed a field differently
  /// the server's value stays, and the local value is kept in [ConflictInfo].
  fieldMerge,
}

/// Local edits a conflict overruled, kept until the app dismisses or restores them.
final class ConflictInfo {
  /// Fields where the server's value replaced the local one.
  const ConflictInfo.fields(this.values) : deletedRemotely = false;

  /// The server deleted a record that had local edits; [values] is the local record.
  const ConflictInfo.deletedRemotely(this.values) : deletedRemotely = true;

  /// Decodes the stored form.
  factory ConflictInfo.fromJson(JsonMap json) => json['deletedRemotely'] == true
      ? ConflictInfo.deletedRemotely(objectField(json, 'values'))
      : ConflictInfo.fields(objectField(json, 'values'));

  /// The local values that lost: changed fields, or the whole record.
  final JsonMap values;

  /// Whether the server deleted the record.
  final bool deletedRemotely;

  /// The stored form.
  JsonMap toJson() => {'deletedRemotely': deletedRemotely, 'values': values};

  /// This conflict with [newer] folded in; the newer value wins per field.
  ConflictInfo combine(ConflictInfo newer) =>
      newer.deletedRemotely || deletedRemotely
      ? newer
      : ConflictInfo.fields({...values, ...newer.values});

  @override
  String toString() =>
      'ConflictInfo(${deletedRemotely ? 'deleted remotely' : 'fields'}: $values)';
}

/// What to do after a conflict.
final class Resolution {
  /// Creates a resolution.
  const Resolution({
    required this.local,
    this.push,
    this.patch = const {},
    this.lost,
  });

  /// The record's new local view, or null if it ends up deleted.
  final JsonMap? local;

  /// The mutation to send on top of the server's version, or null if the local view
  /// already matches the server.
  final MutationKind? push;

  /// The fields to send with a put.
  final JsonMap patch;

  /// The local edits the resolution overruled, if any.
  final ConflictInfo? lost;
}

/// Settles a conflict between the local view and the server's current record.
///
/// [base] is the last server copy the local edits build on, or null if there is
/// none. [local] is null if the record is deleted locally. [server] is null if the
/// server has no such record, which counts as deleted.
Resolution resolveConflict({
  required ConflictStrategy strategy,
  required JsonMap? base,
  required JsonMap? local,
  required ServerRecord? server,
}) {
  final serverData = server?.data;

  // A delete beats an edit, from either side.
  if (serverData == null) {
    return Resolution(
      local: null,
      lost: local == null ? null : ConflictInfo.deletedRemotely(local),
    );
  }
  if (local == null) {
    return const Resolution(local: null, push: MutationKind.delete);
  }

  switch (strategy) {
    case ConflictStrategy.lastWriteWins:
      final patch = diffFields(serverData, local);
      return Resolution(
        local: applyPatch(serverData, patch),
        push: patch.isEmpty ? null : MutationKind.put,
        patch: patch,
      );
    case ConflictStrategy.fieldMerge:
      final (merged, lost) = mergeFields(base ?? const {}, local, serverData);
      final patch = diffFields(serverData, merged);
      return Resolution(
        local: merged,
        push: patch.isEmpty ? null : MutationKind.put,
        patch: patch,
        lost: lost.isEmpty ? null : ConflictInfo.fields(lost),
      );
  }
}

/// A three-way merge of flat records. A missing field counts as null.
///
/// Returns the merged record, and the local values that lost to the server where
/// both sides changed a field to different values.
(JsonMap merged, JsonMap lost) mergeFields(
  JsonMap base,
  JsonMap local,
  JsonMap server,
) {
  final merged = <String, Object?>{};
  final lost = <String, Object?>{};
  for (final key in {...base.keys, ...local.keys, ...server.keys}) {
    final b = base[key], l = local[key], s = server[key];
    if (jsonEquals(l, b)) {
      merged[key] = s;
    } else if (jsonEquals(s, b) || jsonEquals(l, s)) {
      merged[key] = l;
    } else {
      merged[key] = s;
      lost[key] = l;
    }
  }
  return (merged, lost);
}
