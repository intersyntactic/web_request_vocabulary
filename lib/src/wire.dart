import 'dart:convert';
import 'dart:typed_data';

import 'package:checked_json/checked_json.dart';
import 'package:is_sign_in_vocabulary/is_sign_in_vocabulary.dart';
import 'package:is_web_address_vocabulary/is_web_address_vocabulary.dart';

import 'web.dart';

/// Refuses [field] as [what]. Every decode refusal goes through here, and
/// it is never given the refused value: a value can be a signed address
/// carrying a token, a key can be any text a sender chose, and an
/// exception's message ends up in logs with readers the logbook doesn't
/// have. [field] is the label a public decoder's caller passed, a name its
/// own code writes such as `entry.request`, extended only with this file's
/// key names and list positions. A caller must never pass data as that
/// label: it is repeated in the message.
Never _refused(String field, String what) => throw _Refusal('$field: $what');

/// A refusal made by [_refused], so [_readAt] can tell it from a
/// [FormatException] thrown below this package.
final class _Refusal extends FormatException {
  const _Refusal(super.message);
}

/// What [read] returns. A [FormatException] from below this package (the
/// SDK's [Uri], another vocabulary's parser) can repeat the input it read,
/// so every one [read] lets out leaves as a refusal of [field] instead.
/// Every public decoder reads through here, which is what guarantees it;
/// each call into another package's decoder does too, so the refusal names
/// the field that failed.
T _readAt<T>(String field, T Function() read) {
  try {
    return read();
  } on _Refusal {
    rethrow;
  } on FormatException {
    _refused(field, 'not readable');
  }
}

/// [json] as a [JsonObject] holding no key but [keys].
JsonObject _object(Object? json, String field, Set<String> keys) {
  final map = JsonObject.parse(json) ?? _refused(field, 'not an object');
  if (!keys.containsAll(map.keys)) {
    _refused(field, 'carries a key not expected here');
  }
  return map;
}

/// [json] as a [String].
String _string(Object? json, String field) => switch (json) {
  final String s => s,
  _ => _refused(field, 'not a string'),
};

/// [json] as a [String], null when absent or null.
String? _optionalString(Object? json, String field) => switch (json) {
  null => null,
  final String s => s,
  _ => _refused(field, 'not a string'),
};

/// [json] as base64-decoded bytes.
Uint8List _base64(Object? json, String field) {
  final raw = _string(json, field);
  try {
    return base64Decode(raw);
  } on FormatException {
    _refused(field, 'not base64');
  }
}

/// [json] as an [int].
int _int(Object? json, String field) => switch (json) {
  final int n => n,
  _ => _refused(field, 'not an int'),
};

// Method

Object? encodeMethod(Method method) => method.name;

Method decodeMethod(Object? json, [String field = 'method']) =>
    _readAt(field, () {
      final raw = _string(json, field);
      return Method.values.where((m) => m.name == raw).firstOrNull ??
          _refused(field, 'not a method');
    });

// ContentType

Object? encodeContentType(ContentType type) => type.value;

ContentType decodeContentType(Object? json, [String field = 'contentType']) =>
    _readAt(
      field,
      () =>
          ContentType.parse(_string(json, field)) ??
          _refused(field, 'not a media type'),
    );

// RequestBody

Object? encodeRequestBody(RequestBody body) => {
  'text': body.text,
  'contentType': encodeContentType(body.contentType),
};

RequestBody decodeRequestBody(Object? json, [String field = 'body']) =>
    _readAt(field, () {
      final map = _object(json, field, const {'text', 'contentType'});
      return RequestBody(
        _string(map['text'], '$field.text'),
        decodeContentType(map['contentType'], '$field.contentType'),
      );
    });

// ProposedRequest

const _proposedKeys = {'origin', 'method', 'path', 'signIn', 'body', 'keep'};

Object? encodeProposedRequest(ProposedRequest request) => _proposedMap(request);

Map<String, Object?> _proposedMap(ProposedRequest request) => {
  'origin': encodeOrigin(request.origin),
  'method': encodeMethod(request.method),
  'path': encodeWebPath(request.path),
  'signIn': request.signIn == null ? null : encodeSignIn(request.signIn!),
  if (request.body case final body?) 'body': encodeRequestBody(body),
  if (request.keep != BodyToKeep.none) 'keep': encodeBodyToKeep(request.keep),
};

/// A proposal read back. Any key it doesn't name is refused, a grant's
/// `redirects` included: only the airlock grants, so a proposal claiming a
/// grant is forged.
ProposedRequest decodeProposedRequest(
  Object? json, [
  String field = 'request',
]) => _readAt(
  field,
  () => _proposedFrom(_object(json, field, _proposedKeys), field),
);

// GrantedRequest

Object? encodeGrantedRequest(GrantedRequest request) => {
  ..._proposedMap(request.proposed),
  'redirects': encodeRedirectRule(request.redirects),
  'keeps': encodeResponseBodyRule(request.keeps),
};

/// A granted request read back, as a driver's service receives it: the
/// proposed fields, a required `redirects` rule, which, when it stays
/// under a prefix, covers the request itself, and a required `keeps` rule,
/// which keeps JSON fields only of a request that keeps text.
GrantedRequest decodeGrantedRequest(
  Object? json, [
  String field = 'request',
]) => _readAt(field, () {
  final map = _object(json, field, {..._proposedKeys, 'redirects', 'keeps'});
  if (!map.containsKey('redirects')) {
    _refused('$field.redirects', 'missing');
  }
  if (!map.containsKey('keeps')) _refused('$field.keeps', 'missing');
  final redirects = decodeRedirectRule(map['redirects'], '$field.redirects');
  final keeps = decodeResponseBodyRule(map['keeps'], '$field.keeps');
  final proposed = _proposedFrom(map, field);
  return GrantedRequest.under(proposed, redirects, keeps: keeps) ??
      // Names the rule under() refused, for whoever reads the message.
      (keeps.pairsWith(proposed.keep)
          ? _refused('$field.redirects', 'cannot be granted to this request')
          : _refused('$field.keeps', 'cannot be granted to this request'));
});

ProposedRequest _proposedFrom(Map<String, Object?> map, String field) {
  final origin = _readAt(
    '$field.origin',
    () => decodeOrigin(JsonValue.parse(map['origin'])),
  );
  final method = map.containsKey('method')
      ? decodeMethod(map['method'], '$field.method')
      : Method.get;
  final path = map.containsKey('path')
      ? _readAt(
          '$field.path',
          () => decodeWebPath(JsonValue.parse(map['path'])),
        )
      : WebPath.root;
  final signIn = map['signIn'] == null
      ? null
      // Parsed here, not with decodeSignIn, so the refusal says what was
      // wrong: _readAt would turn decodeSignIn's into "not readable".
      : SignIn.parse(_string(map['signIn'], '$field.signIn')) ??
            _refused('$field.signIn', 'not a sign-in');
  final body = map['body'] == null
      ? null
      : decodeRequestBody(map['body'], '$field.body');
  final keep = map.containsKey('keep')
      ? decodeBodyToKeep(map['keep'], '$field.keep')
      : BodyToKeep.none;
  final changing = method.changing;
  return switch ((changing, body)) {
    (final ChangingMethod changing, _) => ProposedRequest.change(
      origin,
      method: changing,
      path: path,
      signIn: signIn,
      body: body,
      keep: keep,
    ),
    (null, null) => ProposedRequest.get(
      origin,
      path: path,
      signIn: signIn,
      keep: keep,
    ),
    (null, RequestBody()) => _refused('$field.body', 'not carried by a GET'),
  };
}

// RedirectRule

Object? encodeRedirectRule(RedirectRule rule) => switch (rule) {
  FollowsNoRedirect() => {'rule': 'none'},
  RedirectsStayUnder(:final under) => {
    'rule': 'stayUnder',
    'under': encodeAddressPrefix(under),
  },
  // Sorted, so one set of sites has one encoding.
  RedirectsTo(:final sites) => {
    'rule': 'to',
    'to': [
      for (final site
          in sites.toList()
            ..sort((a, b) => a.toString().compareTo(b.toString())))
        encodeOrigin(site.origin),
    ],
  },
  RedirectsToAnyPublicSite() => {'rule': 'toAnyPublicSite'},
};

RedirectRule decodeRedirectRule(Object? json, [String field = 'redirects']) =>
    _readAt(field, () => _redirectRule(json, field));

RedirectRule _redirectRule(Object? json, String field) {
  final map = _object(json, field, const {'rule', 'under', 'to'});
  // wire-ok: this is the wire; decodeX pairs with encodeX above
  return switch (map['rule']) {
    'none' when map.length == 1 => const FollowsNoRedirect(),
    'stayUnder' when !map.containsKey('to') => RedirectsStayUnder(
      _readAt(
        '$field.under',
        () => decodeAddressPrefix(JsonValue.parse(map['under'])),
      ),
    ),
    'to' when !map.containsKey('under') => _redirectsTo(map['to'], field),
    'toAnyPublicSite' when map.length == 1 => const RedirectsToAnyPublicSite(),
    'none' ||
    'stayUnder' ||
    'to' ||
    'toAnyPublicSite' => _refused(field, 'carries a field its rule does not'),
    _ => _refused(
      '$field.rule',
      'not "none", "stayUnder", "to" or "toAnyPublicSite"',
    ),
  };
}

/// The sites of a `to` rule: a non-empty list of https sites, none named
/// twice, so one set of sites is read from one spelling of it.
RedirectsTo _redirectsTo(Object? json, String field) {
  final sites = switch (json) {
    [] => _refused('$field.to', 'empty'),
    final List<Object?> list => [
      for (final (i, site) in list.indexed) _httpsSite(site, '$field.to[$i]'),
    ],
    _ => _refused('$field.to', 'not a list'),
  };
  if (sites.toSet().length != sites.length) {
    _refused('$field.to', 'names a site twice');
  }
  // Unreachable: the list is non-empty.
  return RedirectsTo.of(sites) ?? _refused('$field.to', 'not readable');
}

/// One site of a `to` rule, refused at [field] when it is not https.
HttpsOrigin _httpsSite(Object? json, String field) =>
    HttpsOrigin.of(_readAt(field, () => decodeOrigin(JsonValue.parse(json)))) ??
    _refused(field, 'not https');

// BodyToKeep

Object? encodeBodyToKeep(BodyToKeep keep) => keep.name;

BodyToKeep decodeBodyToKeep(Object? json, [String field = 'keep']) =>
    _readAt(field, () {
      final raw = _string(json, field);
      return BodyToKeep.values.where((k) => k.name == raw).firstOrNull ??
          _refused(field, 'not a body to keep');
    });

// ResponseBodyRule

Object? encodeResponseBodyRule(ResponseBodyRule rule) => switch (rule) {
  KeepsWholeBody() => {'rule': 'wholeBody'},
  KeepsJsonFields(:final fields, :final keepsWhetherMorePages) => {
    'rule': 'jsonFields',
    'fields': _encodeFields(fields),
    if (keepsWhetherMorePages) 'morePages': true,
  },
};

/// Each name to `true` for a [KeptScalar], or to its nested fields, in
/// name order, so one rule has one encoding.
Map<String, Object?> _encodeFields(JsonFieldsToKeep fields) => {
  for (final MapEntry(key: name, value: kept) in fields.fields.entries)
    name.value: switch (kept) {
      KeptScalar() => true,
      final JsonFieldsToKeep nested => _encodeFields(nested),
    },
};

ResponseBodyRule decodeResponseBodyRule(
  Object? json, [
  String field = 'keeps',
]) => _readAt(field, () {
  final map = _object(json, field, const {'rule', 'fields', 'morePages'});
  // wire-ok: this is the wire; decodeX pairs with encodeX above
  return switch (map['rule']) {
    'wholeBody' when map.length == 1 => const KeepsWholeBody(),
    'jsonFields' => KeepsJsonFields(
      _fields(map['fields'], '$field.fields'),
      // Written only when true, so one rule has one encoding.
      keepsWhetherMorePages: switch (map['morePages']) {
        null when !map.containsKey('morePages') => false,
        true => true,
        _ => _refused('$field.morePages', 'not true'),
      },
    ),
    'wholeBody' => _refused(field, 'carries a field its rule does not'),
    _ => _refused('$field.rule', 'not "wholeBody" or "jsonFields"'),
  };
});

/// A non-empty object of names, each holding `true` or nested fields. A
/// refusal names [field], the whole tree, and never a name inside it.
JsonFieldsToKeep _fields(Object? json, String field) {
  final map = JsonObject.parse(json) ?? _refused(field, 'not an object');
  return JsonFieldsToKeep.of({
        for (final MapEntry(:key, :value) in map.entries)
          JsonFieldName.parse(key) ??
              _refused(
                field,
                'names a field that is empty or holds "@"',
              ): switch (JsonObject.parse(value)) {
            final nested? => _fields(nested, field),
            null when value == true => const KeptScalar(),
            null => _refused(field, 'holds a value not true or an object'),
          },
      }) ??
      _refused(field, 'empty');
}

// JsonPath

/// Each key as a string and each list position as an int.
Object? encodeJsonPath(JsonPath path) => [
  for (final step in path.steps)
    switch (step) {
      JsonKey(:final name) => name.value,
      JsonIndex(:final index) => index,
    },
];

JsonPath decodeJsonPath(Object? json, [String field = 'path']) =>
    _readAt(field, () {
      final list = switch (json) {
        final List<Object?> list => list,
        _ => _refused(field, 'not a list'),
      };
      return JsonPath([
        for (final (i, step) in list.indexed)
          switch (step) {
            final String name => JsonKey(
              JsonFieldName.parse(name) ??
                  _refused('$field[$i]', 'a key that is empty or holds "@"'),
            ),
            final int index =>
              JsonIndex.of(index) ?? _refused('$field[$i]', 'negative'),
            _ => _refused('$field[$i]', 'not a key or a position'),
          },
      ]);
    });

// ResponseBody

Object? encodeResponseBody(ResponseBody body) => switch (body) {
  NoBody() => {'kind': 'none'},
  TextBody(:final text) => {'kind': 'text', 'text': text},
  BytesBody(:final bytes) => {'kind': 'bytes', 'base64': base64Encode(bytes)},
  BodyNotJson() => {'kind': 'notJson'},
  BodyDoesNotFitFields(:final at) => {
    'kind': 'doesNotFitFields',
    'at': encodeJsonPath(at),
  },
  BodyTooLargeToRecord() => {'kind': 'tooLargeToRecord'},
};

ResponseBody decodeResponseBody(Object? json, [String field = 'body']) =>
    _readAt(field, () => _responseBody(json, field));

ResponseBody _responseBody(Object? json, String field) {
  final map = _object(json, field, const {'kind', 'text', 'base64', 'at'});
  // wire-ok: this is the wire; decodeX pairs with encodeX above
  return switch (map['kind']) {
    'none' when map.length == 1 => const NoBody(),
    'text' when _onlyBeside(map, 'text') => TextBody(
      _string(map['text'], '$field.text'),
    ),
    'bytes' when _onlyBeside(map, 'base64') => BytesBody(
      _base64(map['base64'], '$field.base64'),
    ),
    'notJson' when map.length == 1 => const BodyNotJson(),
    'doesNotFitFields' when _onlyBeside(map, 'at') => BodyDoesNotFitFields(
      decodeJsonPath(map['at'], '$field.at'),
    ),
    'tooLargeToRecord' when map.length == 1 => const BodyTooLargeToRecord(),
    'none' ||
    'text' ||
    'bytes' ||
    'notJson' ||
    'doesNotFitFields' ||
    'tooLargeToRecord' => _refused(field, 'carries a field its kind does not'),
    _ => _refused(
      '$field.kind',
      'not "none", "text", "bytes", "notJson", "doesNotFitFields" or '
          '"tooLargeToRecord"',
    ),
  };
}

/// Whether [map] holds no key but `kind` and [key], which may be missing.
bool _onlyBeside(Map<String, Object?> map, String key) =>
    // wire-ok: a JSON object's own keys, read by decodeResponseBody
    map.keys.every((k) => k == 'kind' || k == key);

// WebResponse

Object? encodeWebResponse(WebResponse response) => {
  ...switch (response) {
    SuccessfulResponse(:final created, :final body) => {
      'outcome': 'successful',
      'created': ?created?.value,
      if (body is! NoBody) 'body': encodeResponseBody(body),
    },
    RedirectNotFollowedResponse(:final notFollowed) => {
      'outcome': 'redirectNotFollowed',
      'notFollowed': encodeRedirectNotFollowed(notFollowed),
    },
    UnsuccessfulResponse(:final refusedBecause) => {
      'outcome': 'unsuccessful',
      'refusedBecause': ?refusedBecause,
    },
  },
  'status': response.status.code,
  if (response.redirects.isNotEmpty)
    'redirects': [for (final site in response.redirects) encodeOrigin(site)],
};

const _successfulKeys = {'outcome', 'status', 'created', 'body', 'redirects'};
const _notFollowedKeys = {'outcome', 'status', 'notFollowed', 'redirects'};
const _unsuccessfulKeys = {'outcome', 'status', 'refusedBecause', 'redirects'};

WebResponse decodeWebResponse(Object? json, [String field = 'webResponse']) =>
    _readAt(field, () => _webResponse(json, field));

WebResponse _webResponse(Object? json, String field) {
  final outcome = _object(json, field, {
    ..._successfulKeys,
    ..._notFollowedKeys,
    ..._unsuccessfulKeys,
  })['outcome'];
  // wire-ok: this is the wire; decodeX pairs with encodeX above
  return switch (outcome) {
    'successful' => _successful(_object(json, field, _successfulKeys), field),
    'redirectNotFollowed' => _notFollowed(
      _object(json, field, _notFollowedKeys),
      field,
    ),
    'unsuccessful' => _unsuccessful(
      _object(json, field, _unsuccessfulKeys),
      field,
    ),
    _ => _refused(
      '$field.outcome',
      'not "successful", "redirectNotFollowed" or "unsuccessful"',
    ),
  };
}

SuccessfulResponse _successful(
  Map<String, Object?> map,
  String field,
) => SuccessfulResponse(
  _status<SuccessfulStatus>(map, field) ?? _refused('$field.status', 'not 2xx'),
  created: switch (_optionalString(map['created'], '$field.created')) {
    null => null,
    final raw => CreatedId.parse(raw) ?? _refused('$field.created', 'empty'),
  },
  body: map.containsKey('body')
      ? decodeResponseBody(map['body'], '$field.body')
      : const NoBody(),
  redirects: _redirects(map, field),
);

RedirectNotFollowedResponse _notFollowed(
  Map<String, Object?> map,
  String field,
) => RedirectNotFollowedResponse(
  _status<RedirectStatus>(map, field) ?? _refused('$field.status', 'not 3xx'),
  decodeRedirectNotFollowed(map['notFollowed'], '$field.notFollowed'),
  redirects: _redirects(map, field),
);

UnsuccessfulResponse _unsuccessful(Map<String, Object?> map, String field) =>
    UnsuccessfulResponse(
      _status<UnsuccessfulStatus>(map, field) ??
          _refused('$field.status', 'not 1xx, 4xx or 5xx'),
      refusedBecause: _optionalString(
        map['refusedBecause'],
        '$field.refusedBecause',
      ),
      redirects: _redirects(map, field),
    );

/// The status in [map] when it is a [S], the range its outcome allows, or
/// null.
S? _status<S extends ResponseStatus>(Map<String, Object?> map, String field) =>
    switch (ResponseStatus.parse(_int(map['status'], '$field.status'))) {
      final S status => status,
      SuccessfulStatus() ||
      RedirectStatus() ||
      UnsuccessfulStatus() ||
      null => null,
    };

// RedirectNotFollowed

Object? encodeRedirectNotFollowed(RedirectNotFollowed notFollowed) =>
    switch (notFollowed) {
      HopRefused(:final why, :final to) => {
        'why': why.name,
        'to': encodeOrigin(to),
      },
      NoHop(:final why) => {'why': why.name},
    };

RedirectNotFollowed decodeRedirectNotFollowed(
  Object? json, [
  String field = 'notFollowed',
]) => _readAt(field, () {
  final map = _object(json, field, const {'why', 'to'});
  final why = _string(map['why'], '$field.why');
  if (WhyNoHop.values.where((w) => w.name == why).firstOrNull
      case final noHop?) {
    if (map.containsKey('to')) {
      _refused(field, 'carries a field its reason does not');
    }
    return NoHop(noHop);
  }
  final refused =
      WhyHopRefused.values.where((w) => w.name == why).firstOrNull ??
      _refused('$field.why', 'not a reason');
  if (!map.containsKey('to')) _refused('$field.to', 'missing');
  return HopRefused(
    refused,
    to: _readAt('$field.to', () => decodeOrigin(JsonValue.parse(map['to']))),
  );
});

List<Origin> _redirects(Map<String, Object?> map, String field) =>
    switch (map['redirects']) {
      null => const [],
      final List<Object?> list => [
        for (final (i, site) in list.indexed)
          _readAt(
            '$field.redirects[$i]',
            () => decodeOrigin(JsonValue.parse(site)),
          ),
      ],
      _ => _refused('$field.redirects', 'not a list'),
    };
