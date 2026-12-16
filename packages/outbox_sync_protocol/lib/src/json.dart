/// A decoded JSON object. Records are flat maps of field name to JSON value.
typedef JsonMap = Map<String, Object?>;

/// Deep equality for decoded JSON values: maps, lists, strings, numbers, bools and null.
bool jsonEquals(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (!b.containsKey(entry.key) || !jsonEquals(entry.value, b[entry.key])) {
        return false;
      }
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!jsonEquals(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

/// The fields of [to] that differ from [from]. A field in [from] that [to] lacks is
/// set to null, so applying the result to [from] gives [to] with those fields null.
JsonMap diffFields(JsonMap from, JsonMap to) => {
  for (final entry in to.entries)
    if (!from.containsKey(entry.key) ||
        !jsonEquals(from[entry.key], entry.value))
      entry.key: entry.value,
  for (final key in from.keys)
    if (!to.containsKey(key) && from[key] != null) key: null,
};

/// [record] with every field in [patch] set. Neither argument is changed.
JsonMap applyPatch(JsonMap record, JsonMap patch) => {...record, ...patch};

/// Reads a required field of type [T] from [json], or throws a [FormatException].
T field<T>(JsonMap json, String name) {
  final value = json[name];
  if (value is T) return value;
  throw FormatException(
    '"$name" must be ${_typeName<T>()}, got ${value.runtimeType}',
  );
}

/// Reads a JSON object field, or throws a [FormatException].
JsonMap objectField(JsonMap json, String name) {
  final value = json[name];
  if (value is Map<String, Object?>) return value;
  throw FormatException('"$name" must be an object, got ${value.runtimeType}');
}

/// Reads a JSON array of objects, or throws a [FormatException].
List<JsonMap> objectListField(JsonMap json, String name) {
  final value = json[name];
  if (value is List && value.every((e) => e is Map<String, Object?>)) {
    return value.cast<JsonMap>();
  }
  throw FormatException('"$name" must be an array of objects');
}

String _typeName<T>() => switch (T) {
  const (String) => 'a string',
  const (int) => 'a whole number',
  const (bool) => 'true or false',
  _ => T.toString(),
};
