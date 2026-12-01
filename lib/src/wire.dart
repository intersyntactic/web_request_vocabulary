import 'dart:convert';
import 'dart:typed_data';

import 'package:is_sign_in_vocabulary/is_sign_in_vocabulary.dart';
import 'package:is_web_address_vocabulary/is_web_address_vocabulary.dart';

import 'web.dart';

/// [json] as a `Map<String, Object?>` holding no key but [keys], or a
/// [FormatException] naming [field] and the first key it doesn't expect.
Map<String, Object?> _object(Object? json, String field, Set<String> keys) {
  final map = switch (json) {
    final Map<String, Object?> map => map,
    _ => throw FormatException('$field: not an object'),
  };
  for (final key in map.keys) {
    if (!keys.contains(key)) {
      throw FormatException('$field.$key: not expected here');
    }
  }
  return map;
}

/// [json] as a [String], or a [FormatException] naming [field].
String _string(Object? json, String field) => switch (json) {
  final String s => s,
  _ => throw FormatException('$field: not a string'),
};

/// [json] as a [String], null when absent or null, or a [FormatException]
/// naming [field].
String? _optionalString(Object? json, String field) => switch (json) {
  null => null,
  final String s => s,
  _ => throw FormatException('$field: not a string'),
};

/// [json] as base64-decoded bytes, or a [FormatException] naming [field].
Uint8List _base64(Object? json, String field) {
  final raw = _string(json, field);
  try {
    return base64Decode(raw);
  } on FormatException {
    throw FormatException('$field: not base64');
  }
}

/// [json] as an [int], or a [FormatException] naming [field].
int _int(Object? json, String field) => switch (json) {
  final int n => n,
  _ => throw FormatException('$field: not an int'),
};

// Method

Object? encodeMethod(Method method) => method.name;

Method decodeMethod(Object? json, [String field = 'method']) {
  final raw = _string(json, field);
  return Method.values.where((m) => m.name == raw).firstOrNull ??
      (throw FormatException('$field: not a method ($raw)'));
}

// ContentType

Object? encodeContentType(ContentType type) => type.value;

ContentType decodeContentType(Object? json, [String field = 'contentType']) {
  final raw = _string(json, field);
  return ContentType.parse(raw) ??
      (throw FormatException('$field: not a media type ($raw)'));
}

// RequestBody

Object? encodeRequestBody(RequestBody body) => {
  'text': body.text,
  'contentType': encodeContentType(body.contentType),
};

RequestBody decodeRequestBody(Object? json, [String field = 'body']) {
  final map = _object(json, field, const {'text', 'contentType'});
  return RequestBody(
    _string(map['text'], '$field.text'),
    decodeContentType(map['contentType'], '$field.contentType'),
  );
}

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
]) => _proposedFrom(_object(json, field, _proposedKeys), field);

// GrantedRequest

Object? encodeGrantedRequest(GrantedRequest request) => {
  ..._proposedMap(request.proposed),
  'redirects': encodeRedirectRule(request.redirects),
};

/// A granted request read back, as a driver's service receives it: the
/// proposed fields and a required `redirects` rule, which, when it stays
/// under a prefix, covers the request itself.
GrantedRequest decodeGrantedRequest(Object? json, [String field = 'request']) {
  final map = _object(json, field, {..._proposedKeys, 'redirects'});
  if (!map.containsKey('redirects')) {
    throw FormatException('$field.redirects: missing');
  }
  final redirects = decodeRedirectRule(map['redirects'], '$field.redirects');
  return GrantedRequest.under(_proposedFrom(map, field), redirects) ??
      (throw FormatException(
        '$field.redirects: does not cover the request it grants',
      ));
}

ProposedRequest _proposedFrom(Map<String, Object?> map, String field) =>
    ProposedRequest(
      decodeOrigin(map['origin'], '$field.origin'),
      method: map.containsKey('method')
          ? decodeMethod(map['method'], '$field.method')
          : Method.get,
      path: map.containsKey('path')
          ? decodeWebPath(map['path'], '$field.path')
          : WebPath.root,
      signIn: map['signIn'] == null
          ? null
          : decodeSignIn(map['signIn'], '$field.signIn'),
      body: map['body'] == null
          ? null
          : decodeRequestBody(map['body'], '$field.body'),
      keep: map.containsKey('keep')
          ? decodeBodyToKeep(map['keep'], '$field.keep')
          : BodyToKeep.none,
    );

// RedirectRule

Object? encodeRedirectRule(RedirectRule rule) => switch (rule) {
  FollowsNoRedirect() => {'rule': 'none'},
  RedirectsStayUnder(:final under) => {
    'rule': 'stayUnder',
    'under': encodeAddressPrefix(under),
  },
};

RedirectRule decodeRedirectRule(Object? json, [String field = 'redirects']) {
  final map = _object(json, field, const {'rule', 'under'});
  // wire-ok: this is the wire; decodeX pairs with encodeX above
  return switch (map['rule']) {
    'none' when !map.containsKey('under') => const FollowsNoRedirect(),
    'none' => throw FormatException('$field.under: not expected here'),
    'stayUnder' => RedirectsStayUnder(
      decodeAddressPrefix(map['under'], '$field.under'),
    ),
    final other => throw FormatException(
      '$field.rule: not "none" or "stayUnder" ($other)',
    ),
  };
}

// BodyToKeep

Object? encodeBodyToKeep(BodyToKeep keep) => keep.name;

BodyToKeep decodeBodyToKeep(Object? json, [String field = 'keep']) {
  final raw = _string(json, field);
  return BodyToKeep.values.where((k) => k.name == raw).firstOrNull ??
      (throw FormatException('$field: not a body to keep ($raw)'));
}

// ResponseBody

Object? encodeResponseBody(ResponseBody body) => switch (body) {
  NoBody() => {'kind': 'none'},
  TextBody(:final text) => {'kind': 'text', 'text': text},
  BytesBody(:final bytes) => {'kind': 'bytes', 'base64': base64Encode(bytes)},
};

ResponseBody decodeResponseBody(Object? json, [String field = 'body']) {
  final map = _object(json, field, const {'kind', 'text', 'base64'});
  // wire-ok: this is the wire; decodeX pairs with encodeX above
  return switch (map['kind']) {
    'none' when map.length == 1 => const NoBody(),
    'text' when !map.containsKey('base64') => TextBody(
      _string(map['text'], '$field.text'),
    ),
    'bytes' when !map.containsKey('text') => BytesBody(
      _base64(map['base64'], '$field.base64'),
    ),
    'none' || 'text' || 'bytes' => throw FormatException(
      '$field: carries a field its kind does not',
    ),
    final other => throw FormatException(
      '$field.kind: not "none", "text" or "bytes" ($other)',
    ),
  };
}

// RedirectedTo

Object? encodeRedirectedTo(RedirectedTo to) => to.value.toString();

RedirectedTo decodeRedirectedTo(Object? json, [String field = 'redirectedTo']) {
  final raw = _string(json, field);
  return RedirectedTo.parse(raw) ??
      (throw FormatException(
        '$field: not an http(s) address without query, fragment or '
        'credentials',
      ));
}

// WebResponse

Object? encodeWebResponse(WebResponse response) => {
  ...switch (response) {
    SuccessfulResponse(:final created, :final body) => {
      'outcome': 'successful',
      'created': ?created,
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
    'redirects': [for (final to in response.redirects) encodeRedirectedTo(to)],
};

const _successfulKeys = {'outcome', 'status', 'created', 'body', 'redirects'};
const _notFollowedKeys = {'outcome', 'status', 'notFollowed', 'redirects'};
const _unsuccessfulKeys = {'outcome', 'status', 'refusedBecause', 'redirects'};

WebResponse decodeWebResponse(Object? json, [String field = 'webResponse']) {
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
    final other => throw FormatException(
      '$field.outcome: not "successful", "redirectNotFollowed" or '
      '"unsuccessful" ($other)',
    ),
  };
}

SuccessfulResponse _successful(Map<String, Object?> map, String field) =>
    SuccessfulResponse(
      _status<SuccessfulStatus>(map, field, '2xx'),
      created: _optionalString(map['created'], '$field.created'),
      body: map.containsKey('body')
          ? decodeResponseBody(map['body'], '$field.body')
          : const NoBody(),
      redirects: _redirects(map, field),
    );

RedirectNotFollowedResponse _notFollowed(
  Map<String, Object?> map,
  String field,
) => RedirectNotFollowedResponse(
  _status<RedirectStatus>(map, field, '3xx'),
  decodeRedirectNotFollowed(map['notFollowed'], '$field.notFollowed'),
  redirects: _redirects(map, field),
);

UnsuccessfulResponse _unsuccessful(Map<String, Object?> map, String field) =>
    UnsuccessfulResponse(
      _status<UnsuccessfulStatus>(map, field, '1xx, 4xx or 5xx'),
      refusedBecause: _optionalString(
        map['refusedBecause'],
        '$field.refusedBecause',
      ),
      redirects: _redirects(map, field),
    );

/// The status in [map], or a [FormatException] when it is not a [S], the
/// [range] its outcome allows.
S _status<S extends ResponseStatus>(
  Map<String, Object?> map,
  String field,
  String range,
) {
  final code = _int(map['status'], '$field.status');
  return switch (ResponseStatus.parse(code)) {
    final S status => status,
    SuccessfulStatus() ||
    RedirectStatus() ||
    UnsuccessfulStatus() ||
    null => throw FormatException('$field.status: not $range ($code)'),
  };
}

// RedirectNotFollowed

Object? encodeRedirectNotFollowed(RedirectNotFollowed notFollowed) => {
  'why': notFollowed.why.name,
  if (notFollowed.to case final to?) 'to': encodeOrigin(to),
};

RedirectNotFollowed decodeRedirectNotFollowed(
  Object? json, [
  String field = 'notFollowed',
]) {
  final map = _object(json, field, const {'why', 'to'});
  final why = _string(map['why'], '$field.why');
  return RedirectNotFollowed(
    WhyNotFollowed.values.where((w) => w.name == why).firstOrNull ??
        (throw FormatException('$field.why: not a reason ($why)')),
    to: map['to'] == null ? null : _hopSite(map['to'], '$field.to'),
  );
}

/// [json] as a hop's site. Its error never repeats [json], which could be a
/// whole signed address, token and all.
Origin _hopSite(Object? json, String field) =>
    Origin.parse(_string(json, field)) ??
    (throw FormatException('$field: not a bare http(s) site'));

List<RedirectedTo> _redirects(Map<String, Object?> map, String field) =>
    switch (map['redirects']) {
      null => const [],
      final List<Object?> list => [
        for (final (i, to) in list.indexed)
          decodeRedirectedTo(to, '$field.redirects[$i]'),
      ],
      _ => throw FormatException('$field.redirects: not a list'),
    };
