import 'dart:convert';
import 'dart:typed_data';

import 'package:is_sign_in_vocabulary/is_sign_in_vocabulary.dart';
import 'package:is_web_address_vocabulary/is_web_address_vocabulary.dart';

import 'header_names.dart';
import 'web.dart';

/// [json] as a `Map<String, Object?>`, or a [FormatException] naming
/// [field].
Map<String, Object?> _object(Object? json, String field) => switch (json) {
  final Map<String, Object?> map => map,
  _ => throw FormatException('$field: not an object'),
};

/// [json] as a [String], or a [FormatException] naming [field].
String _string(Object? json, String field) => switch (json) {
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

// Headers

Object? encodeHeaders(Map<String, String> headers) => headers;

Map<String, String> decodeHeaders(Object? json, [String field = 'headers']) {
  final map = _object(json, field);
  final headers = <String, String>{};
  for (final entry in map.entries) {
    if (isCredentialHeader(entry.key)) {
      throw FormatException(
        "$field.${entry.key}: carries a credential, which is the sign-in's",
      );
    }
    headers[entry.key] = _string(entry.value, '$field.${entry.key}');
  }
  final repeated = headerNameRepeatedIgnoringCase(headers.keys);
  if (repeated != null) {
    throw FormatException(
      '$field.$repeated: names a header already named, ignoring case',
    );
  }
  return Map.unmodifiable(headers);
}

// ProposedRequest

Object? encodeProposedRequest(ProposedRequest request) => _proposedMap(request);

Map<String, Object?> _proposedMap(ProposedRequest request) => {
  'origin': encodeOrigin(request.origin),
  'method': encodeMethod(request.method),
  'path': encodeWebPath(request.path),
  'signIn': request.signIn == null ? null : encodeSignIn(request.signIn!),
  'headers': encodeHeaders(request.headers),
  'body': request.body,
  if (request.keep != BodyToKeep.none) 'keep': encodeBodyToKeep(request.keep),
};

/// A proposal read back. One that names a `grantedPathPrefix` is refused:
/// only the airlock grants, so a proposal claiming a grant is forged.
ProposedRequest decodeProposedRequest(
  Object? json, [
  String field = 'request',
]) {
  final map = _object(json, field);
  if (map.containsKey(_grantedPathPrefix)) {
    throw FormatException(
      '$field.$_grantedPathPrefix: a proposal carries no grant',
    );
  }
  return _proposedFrom(map, field);
}

// GrantedRequest

Object? encodeGrantedRequest(GrantedRequest request) => {
  ..._proposedMap(request.proposed),
  _grantedPathPrefix: encodePathPrefix(request.grantedPathPrefix),
};

/// A granted request read back, as a driver's service receives it: the
/// proposed fields and a required `grantedPathPrefix` covering the path.
GrantedRequest decodeGrantedRequest(Object? json, [String field = 'request']) {
  final map = _object(json, field);
  if (!map.containsKey(_grantedPathPrefix)) {
    throw FormatException('$field.$_grantedPathPrefix: missing');
  }
  final prefix = decodePathPrefix(
    map[_grantedPathPrefix],
    '$field.$_grantedPathPrefix',
  );
  final proposed = _proposedFrom(map, field);
  if (!prefix.covers(proposed.path)) {
    throw FormatException(
      '$field.path: not under $field.$_grantedPathPrefix '
      '(${proposed.path}, $prefix)',
    );
  }
  return GrantedRequest.under(proposed, prefix);
}

const _grantedPathPrefix = 'grantedPathPrefix';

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
      headers: map.containsKey('headers')
          ? decodeHeaders(map['headers'], '$field.headers')
          : const {},
      body: switch (map['body']) {
        null => null,
        final String body => body,
        _ => throw FormatException('$field.body: not a string'),
      },
      keep: map.containsKey('keep')
          ? decodeBodyToKeep(map['keep'], '$field.keep')
          : BodyToKeep.none,
    );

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
  final map = _object(json, field);
  // wire-ok: this is the wire; decodeX pairs with encodeX above
  return switch (map['kind']) {
    'none' => const NoBody(),
    'text' => TextBody(_string(map['text'], '$field.text')),
    'bytes' => BytesBody(_base64(map['base64'], '$field.base64')),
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
        '$field: not an http(s) address without query or credentials',
      ));
}

// WebResponse

Object? encodeWebResponse(WebResponse response) => {
  'status': response.status,
  'created': response.created,
  'refusedBecause': response.refusedBecause,
  if (response.body is! NoBody) 'body': encodeResponseBody(response.body),
  if (response.redirects.isNotEmpty)
    'redirects': [for (final to in response.redirects) encodeRedirectedTo(to)],
};

WebResponse decodeWebResponse(Object? json, [String field = 'webResponse']) {
  final map = _object(json, field);
  return WebResponse(
    status: _int(map['status'], '$field.status'),
    created: switch (map['created']) {
      null => null,
      final String created => created,
      _ => throw FormatException('$field.created: not a string'),
    },
    refusedBecause: switch (map['refusedBecause']) {
      null => null,
      final String why => why,
      _ => throw FormatException('$field.refusedBecause: not a string'),
    },
    body: map.containsKey('body')
        ? decodeResponseBody(map['body'], '$field.body')
        : const NoBody(),
    redirects: switch (map['redirects']) {
      null => const [],
      final List<Object?> list => [
        for (final (i, to) in list.indexed)
          decodeRedirectedTo(to, '$field.redirects[$i]'),
      ],
      _ => throw FormatException('$field.redirects: not a list'),
    },
  );
}
