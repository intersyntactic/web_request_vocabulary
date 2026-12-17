/// Keeps named fields of a site's JSON, read with `dart:convert`.
/// checked_json would refuse a whole body for one number from 2^53 up, and
/// the request that body answers has already run. The caller hands in
/// checked_json's own rules for what is kept, so this library never sees its
/// object type.
library;

import 'dart:convert';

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

  @override
  bool operator ==(Object other) => other is KeptScalar;

  @override
  int get hashCode => (KeptScalar).hashCode;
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
/// works without an account, and so is `webUrl` under a sharing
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

  /// Equal when both name the same fields, each keeping an equal value.
  @override
  bool operator ==(Object other) {
    if (other is! JsonFieldsToKeep || other.fields.length != fields.length) {
      return false;
    }
    for (final MapEntry(key: name, value: kept) in fields.entries) {
      if (other.fields[name] != kept) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll([
    for (final MapEntry(:key, :value) in fields.entries) ...[key, value],
  ]);

  _Fit<Object?> _apply(Object? json, JsonPath at, _Scalars scalars) =>
      switch (json) {
        null => const _Fits(null),
        final Map<String, Object?> object => _applyToObject(
          object,
          at,
          scalars,
        ),
        final List<Object?> list => _applyToList(list, at, scalars),
        _ => _Misfit(at),
      };

  _Fit<Object?> _applyToList(
    List<Object?> list,
    JsonPath at,
    _Scalars scalars,
  ) {
    final kept = <Object?>[];
    for (final (i, item) in list.indexed) {
      final itemAt = at._then(JsonIndex._(i));
      switch (item) {
        case final Map<String, Object?> object:
          switch (_applyToObject(object, itemAt, scalars)) {
            case _Fits(:final value):
              kept.add(value);
            case _Misfit(:final at):
              return _Misfit(at);
          }
        default:
          return _Misfit(itemAt);
      }
    }
    return _Fits(kept);
  }

  _Fit<Map<String, Object?>> _applyToObject(
    Map<String, Object?> object,
    JsonPath at,
    _Scalars scalars,
  ) {
    final kept = <String, Object?>{};
    for (final MapEntry(key: name, value: rule) in fields.entries) {
      if (!object.containsKey(name.value)) continue;
      final value = object[name.value];
      final valueAt = at._then(JsonKey(name));
      final fit = switch (rule) {
        // A number too large for a double (1e400) decodes as infinity,
        // which can't be written back as JSON, and one checked_json refuses
        // could not be read back.
        KeptScalar() => switch (value) {
          null || bool() => _Fits<Object?>(value),
          final String s => _Fits<Object?>(scalars.text(s)),
          final num n when n.isFinite && scalars.number(n) => _Fits<Object?>(n),
          _ => _Misfit<Object?>(valueAt),
        },
        final JsonFieldsToKeep nested => nested._apply(value, valueAt, scalars),
      };
      switch (fit) {
        case _Fits(:final value):
          kept[name.value] = value;
        case _Misfit(:final at):
          return _Misfit(at);
      }
    }
    return _Fits(kept);
  }
}

/// What [JsonFieldsToKeep._apply] found: a kept [T], or where it didn't fit.
sealed class _Fit<T> {
  const _Fit();
}

final class _Fits<T> extends _Fit<T> {
  const _Fits(this.value);

  final T value;
}

final class _Misfit<T> extends _Fit<T> {
  const _Misfit(this.at);

  final JsonPath at;
}

/// What [keepJsonFields] made of a response's body.
sealed class JsonFieldsKept {
  const JsonFieldsKept();
}

/// The kept fields, written as JSON.
final class KeptAsText extends JsonFieldsKept {
  const KeptAsText(this.text);

  final String text;
}

/// The body wasn't one JSON value in UTF-8.
final class NotOneJsonValue extends JsonFieldsKept {
  const NotOneJsonValue();
}

/// The value at [at] isn't what the fields name there.
final class NotFitting extends JsonFieldsKept {
  const NotFitting(this.at);

  final JsonPath at;
}

/// Where an OData service writes the address of the next page.
const _nextLinkName = '@odata.nextLink';

/// How a kept string is written, and whether a kept number may be.
typedef _Scalars = ({String Function(String) text, bool Function(num) number});

/// [fields] of [text], a response's body. With [morePagesName], the kept
/// object also says under that name whether the body's top object holds
/// [_nextLinkName]. Each kept string is written as [keptText] gives it, and
/// a number [keepsNumber] refuses doesn't fit.
JsonFieldsKept keepJsonFields(
  String text,
  JsonFieldsToKeep fields, {
  required String? morePagesName,
  required String Function(String) keptText,
  required bool Function(num) keepsNumber,
}) {
  final scalars = (text: keptText, number: keepsNumber);
  final Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException {
    return const NotOneJsonValue();
  }
  if (morePagesName == null) {
    return switch (json) {
      Map<String, Object?>() || List<Object?>() => switch (fields._apply(
        json,
        JsonPath.top,
        scalars,
      )) {
        _Fits(:final value) => KeptAsText(jsonEncode(value)),
        _Misfit(:final at) => NotFitting(at),
      },
      _ => NotFitting(JsonPath.top),
    };
  }
  final object = switch (json) {
    final Map<String, Object?> object => object,
    _ => null,
  };
  final morePages = switch (object) {
    null => null,
    _ when !object.containsKey(_nextLinkName) => false,
    _ => switch (object[_nextLinkName]) {
      final String link when link.isNotEmpty => true,
      _ => null,
    },
  };
  if (object == null || morePages == null) {
    return NotFitting(JsonPath.top);
  }
  return switch (fields._applyToObject(object, JsonPath.top, scalars)) {
    _Fits(value: final kept) => KeptAsText(
      jsonEncode({...kept, morePagesName: morePages}),
    ),
    _Misfit(:final at) => NotFitting(at),
  };
}
