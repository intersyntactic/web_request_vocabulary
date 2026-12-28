import 'dart:convert';

import 'package:checked_json/checked_json.dart';

/// The kinds of value a public decoder here reads, each with the phrase a
/// refusal uses for it. A decoder's phrase can come only from here, so no
/// caller can hand one text of its own.
enum DecodedValueKind {
  method(WantedPhrase('a method')),
  contentType(WantedPhrase('a media type')),
  requestBody(WantedPhrase('a request body')),
  proposedRequest(WantedPhrase('a proposed request')),
  grantedRequest(WantedPhrase('a granted request')),
  redirectRule(WantedPhrase('a redirect rule')),
  bodyToKeep(WantedPhrase('a body to keep')),
  responseBodyRule(WantedPhrase('a response body rule')),
  jsonPath(WantedPhrase('a JSON path')),
  responseBody(WantedPhrase('a response body')),
  webResponse(WantedPhrase('a web response')),
  redirectNotFollowed(WantedPhrase('a redirect not followed')),
  creationReadingRule(WantedPhrase('a creation reading rule')),
  changingRequests(WantedPhrase('requests that change something')),
  webFetch(WantedPhrase('a web fetch')),
  savesBodyToFile(WantedPhrase('consent to save a body to a file')),
  sendsBuiltFile(WantedPhrase('consent to send a built file')),
  fileByHash(WantedPhrase('"fileByHash"')),
  pathOrTemplate(WantedPhrase('a path, or a template and its fills'));

  const DecodedValueKind(this.phrase);

  /// What a refusal says the value should have been: `a method`.
  final WantedPhrase phrase;
}

/// What a refusal says a text that is no [SiteReason] should have been.
const siteReasonWanted = WantedPhrase(
  'a code word of 1 to 48 letters, digits, "_", "." or "-"',
);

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
