import 'dart:convert';

import 'package:checked_json/checked_json.dart';

/// The kinds of value a public decoder here reads, each with the phrase a
/// refusal uses for it. A decoder's phrase can come only from here, so no
/// caller can hand one text of its own.
enum DecodedValueKind {
  method('a method'),
  contentType('a media type'),
  requestBody('a request body'),
  proposedRequest('a proposed request'),
  grantedRequest('a granted request'),
  redirectRule('a redirect rule'),
  bodyToKeep('a body to keep'),
  responseBodyRule('a response body rule'),
  jsonPath('a JSON path'),
  responseBody('a response body'),
  webResponse('a web response'),
  redirectNotFollowed('a redirect not followed'),
  creationReadingRule('a creation reading rule');

  const DecodedValueKind(this.phrase);

  /// What a refusal says the value should have been: `a method`.
  final String phrase;
}

/// What [read] returns, reading [json]. A [JsonFieldException] is passed
/// on: its message is a path and a phrase, both chosen by code. A
/// [FormatException] from below (the SDK's [Uri] or [base64Decode], another
/// vocabulary's parser) can repeat the input it read as its source, so it
/// leaves as a refusal of [json] saying it should have been [wanted],
/// carrying nothing of what was thrown. Every public decoder reads through
/// here.
///
/// An [Error] is a fault in the code, not in the input, and is let out with
/// its stack. Nothing in this package throws anything but a
/// [JsonFieldException], which refusal_site_test holds.
T readOrRefuse<T>(JsonValue json, DecodedValueKind wanted, T Function() read) {
  try {
    return read();
  } on JsonFieldException {
    rethrow;
  } on FormatException {
    throw JsonFieldException.at(json.path, wanted.phrase);
  }
}

/// [json] as a string read by [parse], or a refusal saying it should have
/// been [wanted], through [readOrRefuse].
T parsedOrRefuse<T extends Object>(
  JsonValue json,
  T? Function(String) parse,
  DecodedValueKind wanted,
) => readOrRefuse(json, wanted, () => json.asParsed(parse, wanted.phrase));
