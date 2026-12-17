import 'package:checked_json/checked_json.dart';
import 'package:is_outcome_vocabulary/is_outcome_vocabulary.dart';

import 'json_fields_to_keep.dart';
import 'refusal_boundary.dart';
import 'web.dart';
import 'wire.dart';

/// A 4xx status a [CreationReadingRule] names as a refusal: the site
/// answered and did nothing. A 5xx can't be one, since a server that failed
/// may have acted before it did.
final class RefusingStatus implements Comparable<RefusingStatus> {
  const RefusingStatus._(this.code);

  /// [code] as a refusing status, or null unless it is 400 to 499.
  static RefusingStatus? parse(int code) =>
      code >= 400 && code < 500 ? RefusingStatus._(code) : null;

  final int code;

  @override
  int compareTo(RefusingStatus other) => code.compareTo(other.code);

  @override
  bool operator ==(Object other) =>
      other is RefusingStatus && other.code == code;

  @override
  int get hashCode => code.hashCode;

  @override
  String toString() => '$code';
}

/// A reason a site gives in a 2xx body for not doing what was asked, as
/// Slack's `internal_error`: 1 to [CreationReadingRule.reasonLength] code
/// units, the most of a reason an outcome carries.
final class SiteReason implements Comparable<SiteReason> {
  const SiteReason._(this.text);

  /// [text] as a site's reason, or null when it is empty or longer than
  /// [CreationReadingRule.reasonLength].
  static SiteReason? parse(String text) =>
      text.isNotEmpty && text.length <= CreationReadingRule.reasonLength
      ? SiteReason._(text)
      : null;

  final String text;

  @override
  int compareTo(SiteReason other) => text.compareTo(other.text);

  @override
  bool operator ==(Object other) => other is SiteReason && other.text == text;

  @override
  int get hashCode => text.hashCode;

  @override
  String toString() => text;
}

/// Where a 2xx body holds the site's reason for answering `false` at an
/// [OkField], and the reasons in [refusedWhen] that the site says it gives
/// only when it carried out nothing, as Slack's `channel_not_found`. A
/// `false` with one of them is a refusal; with any other reason, or none,
/// it is read as not knowing whether anything was created.
final class ReasonField {
  ReasonField(this.at, {required Iterable<SiteReason> refusedWhen})
    : refusedWhen = Set.unmodifiable(refusedWhen);

  final JsonPath at;
  final Set<SiteReason> refusedWhen;

  @override
  bool operator ==(Object other) =>
      other is ReasonField &&
      other.at == at &&
      other.refusedWhen.length == refusedWhen.length &&
      other.refusedWhen.containsAll(refusedWhen);

  @override
  int get hashCode => Object.hash(at, Object.hashAllUnordered(refusedWhen));
}

/// Where a 2xx body says whether it did what was asked, as Slack's
/// `{"ok": false, "error": "…"}` does: the value at [okAt] is `true` when it
/// did and `false` when it did not, and [reason], when there is one, says
/// where the site's reason for a `false` is and which reasons mean it
/// created nothing. A `false` with no [reason] is never a refusal.
final class OkField {
  const OkField(this.okAt, {this.reason});

  final JsonPath okAt;
  final ReasonField? reason;

  @override
  bool operator ==(Object other) =>
      other is OkField && other.okAt == okAt && other.reason == reason;

  @override
  int get hashCode => Object.hash(okAt, reason);
}

/// How to read the responses to requests that create something, such as
/// the messages of one reply, as one [Outcome]: which answers are a
/// refusal, and where a 2xx body names what it created. It names no
/// service; a grant carries it as data, so the airlock decides it with the
/// rest of the request.
///
/// A refusal is only what the rule names: a status in [refusingStatuses],
/// or a 2xx whose [okField] holds `false`, that names no id at [createdAt],
/// and whose reason is one the [ReasonField] lists in
/// [ReasonField.refusedWhen]. Every other answer that created nothing
/// readable stops the outcome partway. There is no way to say "otherwise,
/// nothing was created", so a wrong rule can call a named 4xx or a `false`
/// with a named reason not created, and can never call a 5xx, a dropped
/// connection, an unreadable body or a reason the site added later not
/// created.
///
/// A grant for these requests keeps [keeps], derived from the rule's own
/// paths, so the body the rule reads always holds every field it reads.
final class CreationReadingRule {
  CreationReadingRule._(
    Iterable<RefusingStatus> refusingStatuses,
    this.okField,
    this.createdAt,
    JsonFieldsToKeep fields,
  ) : refusingStatuses = Set.unmodifiable(refusingStatuses),
      keeps = KeepsJsonFields(fields);

  /// A rule refusing on [refusingStatuses] and [okField] and reading the id
  /// at [createdAt], or null when its paths can't all be kept by one
  /// [JsonFieldsToKeep]: a path that is empty, ends in a list position or
  /// holds two positions in a row, or whose keys begin another path's keys
  /// (one field can't be kept both as a value and as an object).
  static CreationReadingRule? of({
    required Iterable<RefusingStatus> refusingStatuses,
    OkField? okField,
    required JsonPath createdAt,
  }) => switch (_fieldsReading([
    createdAt,
    ?okField?.okAt,
    ?okField?.reason?.at,
  ])) {
    final fields? => CreationReadingRule._(
      refusingStatuses,
      okField,
      createdAt,
      fields,
    ),
    null => null,
  };

  /// What a grant for these requests keeps of a 2xx body: exactly the
  /// fields at [createdAt], and at [okField]'s paths when there is one. A
  /// position in a path keeps that field in every item of the list.
  final KeepsJsonFields keeps;

  /// The 4xx statuses that mean the site refused and created nothing.
  final Set<RefusingStatus> refusingStatuses;

  /// Where a 2xx body says it refused, when the site answers a refusal
  /// with a 2xx; null when it never does.
  final OkField? okField;

  /// Where a 2xx body holds the id of what it created: a non-empty string,
  /// or a whole number, read as its digits.
  final JsonPath createdAt;

  /// The most UTF-16 code units of a site's reason an outcome carries,
  /// before the `…` that marks where it was cut.
  static const reasonLength = 200;

  /// What became of the requests [sent], in the order they were sent: each
  /// one's outcome from a [CarriesOutWebRequests].
  ///
  /// [Ran] with every created id when each request created something.
  /// [NothingRan] when none did and each was a named refusal or a request
  /// the driver never sent. Otherwise [StoppedPartway]: its `done` is every
  /// id read, in order, even one a request that stopped named, and its
  /// `why` names each request that created nothing or may have. `done`
  /// doesn't say which request an id came from; `why` places the gaps. So a first message posted and a second refused leaves the
  /// first one's id, and the reply is never read as unposted. No request
  /// sent is [NothingRan].
  ///
  /// A response that came after a redirect is never read: its body is
  /// another site's, not the one this rule describes. The outcome carries
  /// ids and reasons, never a body.
  ///
  /// Its `whatWouldFixIt` is the one every request that created nothing or
  /// may have gave, and null when they differ or any gave none: one fix
  /// that would get every failed request through, or no claim. A request
  /// whose response was read as refused or unknown gives none.
  Outcome<List<CreatedId>> outcomeOf(List<Outcome<WebResponse>> sent) {
    if (sent.isEmpty) return const NothingRan('no request was sent');
    final created = <CreatedId>[];
    final notCreated = <String>[];
    final fixes = <WhatWouldFixIt?>{};
    var anyUnknown = false;
    for (final (i, outcome) in sent.indexed) {
      final step = sent.length == 1 ? '' : 'request ${i + 1}: ';
      final read = switch (outcome) {
        Ran(:final output) => _read(output),
        NothingRan(:final why) => _Refused(why),
        // A response the driver finished with is read for its id, and the
        // step stays unknown whatever it says.
        StoppedPartway(:final why, :final done) => _Unknown(
          why,
          id: switch (done) {
            final response? => switch (_read(response)) {
              _Created(:final id) => id,
              _Unknown(:final id) => id,
              _Refused() => null,
            },
            null => null,
          },
        ),
      };
      final fix = switch (outcome) {
        NothingRan(:final whatWouldFixIt) ||
        StoppedPartway(:final whatWouldFixIt) => whatWouldFixIt,
        Ran() => null,
      };
      switch (read) {
        case _Created(:final id):
          created.add(id);
        case _Refused(:final why):
          notCreated.add('$step$why');
          fixes.add(fix);
        case _Unknown(:final why, :final id):
          if (id != null) created.add(id);
          notCreated.add('$step$why');
          fixes.add(fix);
          anyUnknown = true;
      }
    }
    if (notCreated.isEmpty) return Ran(List.unmodifiable(created));
    final why = notCreated.join('; ');
    final whatWouldFixIt = fixes.length == 1 ? fixes.single : null;
    if (created.isEmpty && !anyUnknown) {
      return NothingRan(why, whatWouldFixIt: whatWouldFixIt);
    }
    return StoppedPartway(
      why: why,
      done: List.unmodifiable(created),
      whatWouldFixIt: whatWouldFixIt,
    );
  }

  _Reading _read(WebResponse response) {
    if (response.redirects.isNotEmpty) {
      return _Unknown(
        '${response.status} after a redirect, from a site the rule '
        "doesn't describe",
      );
    }
    return switch (response) {
      UnsuccessfulResponse(:final status, :final refusedBecause) =>
        switch (RefusingStatus.parse(status.code)) {
          final refusing? when refusingStatuses.contains(refusing) => _Refused(
            refusedBecause == null
                ? 'refused: $status'
                : 'refused: $status ${_clipped(refusedBecause)}',
          ),
          _ => _Unknown('$status'),
        },
      RedirectNotFollowedResponse(:final status) => _Unknown(
        '$status, a redirect not followed',
      ),
      SuccessfulResponse(:final status, body: TextBody(:final text)) =>
        _readBody(status, text),
      SuccessfulResponse(:final status) => _Unknown(
        '$status with no body kept as text',
      ),
    };
  }

  _Reading _readBody(SuccessfulStatus status, String text) {
    final JsonValue body;
    try {
      body = JsonValue.decode(text);
    } on FormatException {
      return _Unknown(
        '$status with a body that is not JSON checked_json reads',
      );
    }
    final id = _idIn(body);
    if (okField case final okField?) {
      final ok = _at(body, okField.okAt);
      if (ok is! JsonBoolean) {
        return _Unknown(
          '$status with no true or false at ${okField.okAt}',
          id: id,
        );
      }
      if (!ok.asBoolean()) {
        final field = okField.reason;
        final reason = switch (field) {
          final field? => _text(_at(body, field.at)),
          null => null,
        };
        // A refusal that names an id contradicts itself; it may have
        // created what it names, whatever reason it gives.
        if (id != null) {
          return _Unknown(
            reason == null
                ? '$status, ${okField.okAt} false beside an id'
                : '$status, ${okField.okAt} false beside an id: '
                      '${_clipped(reason)}',
            id: id,
          );
        }
        // The whole reason is matched, never a cut one: a long unknown
        // reason must not match a listed one it begins with.
        final refused = switch ((field, reason)) {
          (final field?, final text?) => switch (SiteReason.parse(text)) {
            final site? => field.refusedWhen.contains(site),
            null => false,
          },
          _ => false,
        };
        final said = reason == null
            ? '$status, ${okField.okAt} false'
            : '$status, ${okField.okAt} false: ${_clipped(reason)}';
        if (refused) return _Refused('refused: $said');
        return _Unknown('$said, not a reason the rule names a refusal');
      }
    }
    return switch (id) {
      final id? => _Created(id),
      null => _Unknown('$status with no id at $createdAt'),
    };
  }

  /// The id at [createdAt] in [body], or null when there is none.
  CreatedId? _idIn(JsonValue body) {
    final at = _at(body, createdAt);
    return switch (_text(at)) {
      final text? => CreatedId.parse(text),
      null when at is JsonNumber => switch (wholeNumber(at.toJson())) {
        final whole? => CreatedId.parse('$whole'),
        null => null,
      },
      null => null,
    };
  }

  /// [json] as `{"refusingStatuses": [429], "ok": {"at": ["ok"],
  /// "reason": {"at": ["error"], "refusedWhen": ["channel_not_found"]}},
  /// "createdAt": ["ts"]}`, with `ok` and its `reason` each only when there
  /// is one. Statuses and reasons are sorted, and each list is written even
  /// when empty.
  JsonObject toJson() => JsonObject.of({
    'refusingStatuses': [
      for (final status in refusingStatuses.toList()..sort()) status.code,
    ],
    if (okField case final okField?)
      'ok': {
        'at': encodeJsonPath(okField.okAt),
        if (okField.reason case final reason?)
          'reason': {
            'at': encodeJsonPath(reason.at),
            'refusedWhen': [
              for (final site in reason.refusedWhen.toList()..sort()) site.text,
            ],
          },
      },
    'createdAt': encodeJsonPath(createdAt),
  });

  /// The rule [json] holds, as [toJson] writes it. A [JsonFieldException]
  /// naming the field by its path when a field is missing, of the wrong
  /// kind or not one of these, a status is not 400 to 499 or is listed
  /// twice, a reason is empty, longer than [reasonLength] or listed twice,
  /// a path step is not a key (non-empty, no `@`) or a position
  /// (not negative), or the paths are ones [of] refuses. It names fields,
  /// never what they held.
  factory CreationReadingRule.fromJson(JsonValue json) => readOrRefuse(
    json,
    DecodedValueKind.creationReadingRule,
    () => json.asObject().strictly(
      (r) =>
          CreationReadingRule.of(
            refusingStatuses: _statusesFrom(r.value('refusingStatuses')),
            okField: switch (r.valueOrNull('ok')) {
              final ok? => ok.asObject().strictly(
                (ok) => OkField(
                  decodeJsonPath(ok.value('at')),
                  reason: switch (ok.valueOrNull('reason')) {
                    final reason? => reason.asObject().strictly(
                      (reason) => ReasonField(
                        decodeJsonPath(reason.value('at')),
                        refusedWhen: _reasonsFrom(reason.value('refusedWhen')),
                      ),
                    ),
                    null => null,
                  },
                ),
              ),
              null => null,
            },
            createdAt: decodeJsonPath(r.value('createdAt')),
          ) ??
          (throw JsonFieldException.at(
            r.path,
            const WantedPhrase('paths one set of kept JSON fields can hold'),
          )),
    ),
  );

  @override
  bool operator ==(Object other) =>
      other is CreationReadingRule &&
      other.refusingStatuses.length == refusingStatuses.length &&
      other.refusingStatuses.containsAll(refusingStatuses) &&
      other.okField == okField &&
      other.createdAt == createdAt;

  @override
  int get hashCode => Object.hash(
    Object.hashAllUnordered(refusingStatuses),
    okField,
    createdAt,
  );
}

/// What one response says, read by a [CreationReadingRule].
sealed class _Reading {
  const _Reading();
}

/// It created [id].
final class _Created extends _Reading {
  const _Created(this.id);

  final CreatedId id;
}

/// A refusal the rule names: nothing was created, for [why].
final class _Refused extends _Reading {
  const _Refused(this.why);

  final String why;
}

/// Neither: something may have been created, for [why]. [id] is an id the
/// body named even so, kept so `done` holds every id read.
final class _Unknown extends _Reading {
  const _Unknown(this.why, {this.id});

  final String why;
  final CreatedId? id;
}

/// The value at [path] in [json], or null when a step finds nothing there.
JsonValue? _at(JsonValue json, JsonPath path) {
  var at = json;
  for (final step in path.steps) {
    final next = switch (step) {
      JsonKey(:final name) => JsonObject.parse(
        at,
      )?.valueAtKeyFromData(name.value),
      JsonIndex(:final index) =>
        at is JsonList && index < at.length ? at.elementAt(index) : null,
    };
    if (next == null) return null;
    at = next;
  }
  return at;
}

/// [json]'s text, when it is a non-empty string.
String? _text(JsonValue? json) =>
    json is JsonString && json.asString().isNotEmpty ? json.asString() : null;

/// [reason], cut to [CreationReadingRule.reasonLength] code units and
/// marked `…` when longer, never between the two halves of a surrogate
/// pair.
String _clipped(String reason) {
  if (reason.length <= CreationReadingRule.reasonLength) return reason;
  var end = CreationReadingRule.reasonLength;
  final last = reason.codeUnitAt(end - 1);
  if (last >= 0xd800 && last <= 0xdbff) end--;
  return '${reason.substring(0, end)}…';
}

/// One set of kept fields holding every field [paths] reach, a position
/// keeping that field in every item of its list; or null when a path is
/// empty, ends in a position, holds two positions in a row, or reads a
/// field another path reads another way: as a value against an object, or
/// as a list against an object.
JsonFieldsToKeep? _fieldsReading(List<JsonPath> paths) {
  final top = _KeptFieldTree();
  for (final path in paths) {
    if (path.steps.isEmpty || path.steps.last is! JsonKey) return null;
    final keys = <({bool inList, JsonFieldName name})>[];
    var inList = false;
    for (final step in path.steps) {
      switch (step) {
        case JsonKey(:final name):
          keys.add((inList: inList, name: name));
          inList = false;
        case JsonIndex():
          // A list of lists can't be kept: each item of a kept list must
          // be an object.
          if (inList) return null;
          inList = true;
      }
    }
    if (!top.add(keys)) return null;
  }
  return top.fields();
}

/// The fields a [CreationReadingRule] reads, each key with whether it is
/// reached through a list.
final class _KeptFieldTree {
  final _below = <JsonFieldName, _KeptFieldTree>{};

  /// Whether this field is read as a value, not as an object of fields.
  var _isValue = false;

  /// Whether the fields below are read in each item of a list (true) or in
  /// an object (false); null until one is added.
  bool? _belowInList;

  /// Adds the field [keys] reach as a value; false when that field, or one
  /// on the way to it, is already read another way.
  bool add(List<({bool inList, JsonFieldName name})> keys) {
    var tree = this;
    for (final (:inList, :name) in keys) {
      if (tree._isValue) return false;
      if ((tree._belowInList ??= inList) != inList) return false;
      tree = tree._below.putIfAbsent(name, _KeptFieldTree.new);
    }
    if (tree._below.isNotEmpty) return false;
    tree._isValue = true;
    return true;
  }

  JsonFieldsToKeep? fields() {
    final kept = <JsonFieldName, KeptJsonValue>{};
    for (final MapEntry(key: name, value: tree) in _below.entries) {
      if (tree._isValue) {
        kept[name] = const KeptScalar();
        continue;
      }
      final nested = tree.fields();
      if (nested == null) return null;
      kept[name] = nested;
    }
    return JsonFieldsToKeep.of(kept);
  }
}

Set<SiteReason> _reasonsFrom(JsonValue json) {
  final reasons = <SiteReason>{};
  for (final item in json.asList()) {
    final reason =
        SiteReason.parse(item.asString()) ??
        (throw JsonFieldException.at(
          item.path,
          const WantedPhrase('a reason of 1 to 200 UTF-16 code units'),
        ));
    if (!reasons.add(reason)) {
      throw JsonFieldException.at(
        item.path,
        const WantedPhrase('a reason not listed before'),
      );
    }
  }
  return reasons;
}

Set<RefusingStatus> _statusesFrom(JsonValue json) {
  final statuses = <RefusingStatus>{};
  for (final item in json.asList()) {
    final status =
        RefusingStatus.parse(item.asInteger()) ??
        (throw JsonFieldException.at(
          item.path,
          const WantedPhrase('a status from 400 to 499'),
        ));
    if (!statuses.add(status)) {
      throw JsonFieldException.at(
        item.path,
        const WantedPhrase('a status not listed before'),
      );
    }
  }
  return statuses;
}
