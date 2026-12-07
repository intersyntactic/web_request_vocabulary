part of 'web.dart';

/// One step into a JSON value: a key of an object or a position in a list.
sealed class JsonPathStep {
  const JsonPathStep();
}

/// The value under [name] in an object. A [JsonFieldName] holds no `@`, so
/// no path can name a JSON annotation.
final class JsonKey extends JsonPathStep {
  const JsonKey(this.name);

  final JsonFieldName name;

  @override
  bool operator ==(Object other) => other is JsonKey && other.name == name;

  @override
  int get hashCode => name.hashCode;
}

/// The value at [index] in a list, counting from 0.
final class JsonIndex extends JsonPathStep {
  const JsonIndex._(this.index);

  /// [index] as a step, or null when it is negative.
  static JsonIndex? of(int index) => index < 0 ? null : JsonIndex._(index);

  final int index;

  @override
  bool operator ==(Object other) => other is JsonIndex && other.index == index;

  @override
  int get hashCode => index.hashCode;
}

/// Where a value sits inside a JSON document, as the steps from its top.
/// Empty for the top itself.
final class JsonPath {
  JsonPath(Iterable<JsonPathStep> steps) : steps = List.unmodifiable(steps);

  static final top = JsonPath(const []);

  final List<JsonPathStep> steps;

  JsonPath _then(JsonPathStep step) => JsonPath([...steps, step]);

  @override
  bool operator ==(Object other) {
    if (other is! JsonPath || other.steps.length != steps.length) return false;
    for (final (i, step) in steps.indexed) {
      if (step != other.steps[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(steps);

  /// `$` for the top, then `.name` for each key and `[i]` for each position.
  @override
  String toString() => [
    r'$',
    for (final step in steps)
      switch (step) {
        JsonKey(:final name) => '.$name',
        JsonIndex(:final index) => '[$index]',
      },
  ].join();
}

/// A key of a JSON object that a rule may name, as a [JsonFieldsToKeep] or
/// a [JsonKey] does: not empty, and holding no `@`.
///
/// An `@` marks a JSON annotation, as an OData service writes them: on an
/// object (`@microsoft.graph.downloadUrl`, a link anyone holding it can
/// download with) and on a property (`content@odata.mediaReadLink`). None
/// can be named, so a rule can't let one through by naming it.
final class JsonFieldName implements Comparable<JsonFieldName> {
  const JsonFieldName._(this.value);

  /// [raw] as a name, or null when it is empty or holds an `@`.
  static JsonFieldName? parse(String raw) =>
      raw.isEmpty || raw.contains('@') ? null : JsonFieldName._(raw);

  final String value;

  @override
  int compareTo(JsonFieldName other) => value.compareTo(other.value);

  @override
  bool operator ==(Object other) =>
      other is JsonFieldName && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => value;
}

/// What a [JsonFieldsToKeep] keeps of the value under one of its names.
sealed class KeptJsonValue {
  const KeptJsonValue();
}

/// The value kept as it is: only a string, a finite number, true, false or
/// null. An object or a list there doesn't fit, since it could hold
/// anything; nor does a number too large to write back.
final class KeptScalar extends KeptJsonValue {
  const KeptScalar();
}

/// The fields of a JSON object to keep, each named one by what of its
/// value is kept. Every other key is dropped, never looked at. Never empty.
///
/// Applied to an object, it keeps each named key that is there; one that
/// isn't stays missing, since a site leaves a field out where it doesn't
/// apply (Microsoft Graph writes `folder` only on a folder). Applied to a
/// list, it is applied to each item, and each item must be an object: a
/// null item doesn't fit. A null under a name that expects fields is kept
/// as null, since a site writes one where a field has no value.
///
/// It goes by name and can't see what a value means, and one name can mean
/// two things. In Microsoft Graph, `url` under `thumbnails` is a link that
/// works without a sign-in, and so is `webUrl` under a sharing
/// permission's `link` when its scope is anonymous, though a drive item's
/// own `webUrl` asks for one. A rule must not name a field whose value can
/// be a credential anywhere the rule applies.
final class JsonFieldsToKeep extends KeptJsonValue {
  JsonFieldsToKeep._(this.fields);

  /// [fields] as fields to keep, or null when there are none.
  static JsonFieldsToKeep? of(Map<JsonFieldName, KeptJsonValue> fields) =>
      fields.isEmpty
      ? null
      : JsonFieldsToKeep._(
          Map.unmodifiable({
            for (final name in fields.keys.toList()..sort())
              name: fields[name]!,
          }),
        );

  /// Sorted by name.
  final Map<JsonFieldName, KeptJsonValue> fields;

  _Fit _apply(Object? json, JsonPath at) => switch (json) {
    null => const _Fits(null),
    final Map<String, Object?> object => _applyToObject(object, at),
    final List<Object?> list => _applyToList(list, at),
    _ => _Misfit(at),
  };

  _Fit _applyToList(List<Object?> list, JsonPath at) {
    final kept = <Object?>[];
    for (final (i, item) in list.indexed) {
      final itemAt = at._then(JsonIndex._(i));
      switch (item) {
        case final Map<String, Object?> object:
          switch (_applyToObject(object, itemAt)) {
            case _Fits(:final value):
              kept.add(value);
            case final _Misfit misfit:
              return misfit;
          }
        default:
          return _Misfit(itemAt);
      }
    }
    return _Fits(kept);
  }

  _Fit _applyToObject(Map<String, Object?> object, JsonPath at) {
    final kept = <String, Object?>{};
    for (final MapEntry(key: name, value: rule) in fields.entries) {
      if (!object.containsKey(name.value)) continue;
      final value = object[name.value];
      final valueAt = at._then(JsonKey(name));
      final fit = switch (rule) {
        // A number too large for a double (1e400) decodes as infinity,
        // which can't be written back as JSON.
        KeptScalar() => switch (value) {
          null || String() || bool() => _Fits(value),
          final num n when n.isFinite => _Fits(n),
          _ => _Misfit(valueAt),
        },
        final JsonFieldsToKeep nested => nested._apply(value, valueAt),
      };
      switch (fit) {
        case _Fits(:final value):
          kept[name.value] = value;
        case _Misfit():
          return fit;
      }
    }
    return _Fits(kept);
  }
}

/// What [JsonFieldsToKeep._apply] found.
sealed class _Fit {
  const _Fit();
}

final class _Fits extends _Fit {
  const _Fits(this.value);

  final Object? value;
}

final class _Misfit extends _Fit {
  const _Misfit(this.at);

  final JsonPath at;
}

/// What of a 2xx response's body a [GrantedRequest] lets through, carried
/// whole from the rule that granted it, so the model can't widen it.
sealed class ResponseBodyRule {
  const ResponseBodyRule();

  /// Whether this rule can be granted to a request keeping [keep].
  bool pairsWith(BodyToKeep keep);
}

/// The body as [ProposedRequest.keep] asks.
final class KeepsWholeBody extends ResponseBodyRule {
  const KeepsWholeBody();

  @override
  bool pairsWith(BodyToKeep keep) => true;
}

/// Only [fields] of a JSON body, for a request that keeps text. The driver
/// gives the body to [keepFrom] and keeps what it returns.
final class KeepsJsonFields extends ResponseBodyRule {
  const KeepsJsonFields(this.fields);

  final JsonFieldsToKeep fields;

  @override
  bool pairsWith(BodyToKeep keep) => keep == BodyToKeep.text;

  /// [bytes], a 2xx response's body, as a [TextBody] holding only
  /// [fields], or a [BodyNotKept] saying why not; never the body as sent.
  ///
  /// It is [BodyNotJson] unless [bytes] are UTF-8 with no byte order mark
  /// holding one JSON value and nothing after it: nothing is repaired. It is
  /// [BodyDoesNotFitFields] where a named field holds a value of the wrong
  /// kind, or when the top is neither an object nor a list of objects.
  ///
  /// The text is the kept value written again, not a slice of the body: key
  /// order, spacing and how a number is spelled can differ (1 can come back
  /// as 1.0, a whole number past 64 bits as a decimal), and of a key the
  /// body repeated only the last value is there. What comes back is exactly
  /// what was checked.
  ResponseBody keepFrom(List<int> bytes) {
    // utf8.decode drops a leading byte order mark without saying so.
    if (bytes case [0xef, 0xbb, 0xbf, ...]) return const BodyNotJson();
    final String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      return const BodyNotJson();
    }
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      return const BodyNotJson();
    }
    return switch (json) {
      Map<String, Object?>() || List<Object?>() => switch (fields._apply(
        json,
        JsonPath.top,
      )) {
        _Fits(:final value) => TextBody(jsonEncode(value)),
        _Misfit(:final at) => BodyDoesNotFitFields(at),
      },
      _ => BodyDoesNotFitFields(JsonPath.top),
    };
  }
}

/// A 2xx body a [KeepsJsonFields] rule kept none of. The request was
/// carried out: only its body is withheld.
sealed class BodyNotKept extends ResponseBody {
  const BodyNotKept();
}

/// The body wasn't one JSON value in UTF-8.
final class BodyNotJson extends BodyNotKept {
  const BodyNotJson();
}

/// The body was JSON, but at [at] a value isn't what the rule names there.
/// [KeepsJsonFields.keepFrom] builds [at] from the rule's own names and
/// list positions, never a key of the body's that the rule didn't name.
/// One read back from the wire is the driver's word for that; its names
/// are [JsonFieldName]s, so at least none is a JSON annotation.
final class BodyDoesNotFitFields extends BodyNotKept {
  const BodyDoesNotFitFields(this.at);

  final JsonPath at;
}
