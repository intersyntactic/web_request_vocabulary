part of 'web.dart';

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

  @override
  bool operator ==(Object other) => other is KeepsWholeBody;

  @override
  int get hashCode => (KeepsWholeBody).hashCode;
}

/// Only [fields] of a JSON body, for a request that keeps text. The driver
/// gives the body to [keepFrom] and keeps what it returns.
///
/// With [keepsWhetherMorePages], it also keeps whether an OData service
/// (Microsoft Graph) said there are more pages, and never where they are:
/// only whether the top object holds `@odata.nextLink`, written as true or
/// false under [morePagesName]. The link itself is a full address that can
/// carry a token, and never comes back.
final class KeepsJsonFields extends ResponseBodyRule {
  const KeepsJsonFields(this.fields, {this.keepsWhetherMorePages = false});

  final JsonFieldsToKeep fields;

  /// Whether the kept object says if the site has more pages.
  final bool keepsWhetherMorePages;

  /// Where the kept object says whether there are more pages. It holds an
  /// `@`, so no [JsonFieldName] can be it: no kept field can take its
  /// place or be read as it.
  static const morePagesName = '@morePages';

  @override
  bool pairsWith(BodyToKeep keep) => keep == BodyToKeep.text;

  /// Equal when both keep equal [fields] and both or neither keep
  /// [keepsWhetherMorePages].
  @override
  bool operator ==(Object other) =>
      other is KeepsJsonFields &&
      other.fields == fields &&
      other.keepsWhetherMorePages == keepsWhetherMorePages;

  @override
  int get hashCode => Object.hash(fields, keepsWhetherMorePages);

  /// [bytes], a 2xx response's body, as a [TextBody] holding only
  /// [fields] (and [morePagesName], with [keepsWhetherMorePages]), or a
  /// [BodyNotKept] saying why not; never the body as sent.
  ///
  /// It is [BodyNotJson] unless [bytes] are UTF-8 with no byte order mark
  /// holding one JSON value and nothing after it: nothing is repaired. It is
  /// [BodyDoesNotFitFields] where a named field holds a value of the wrong
  /// kind, or when the top is neither an object nor a list of objects.
  ///
  /// With [keepsWhetherMorePages], the kept object always holds
  /// [morePagesName]: true when the body's top object holds
  /// `@odata.nextLink` as a string that isn't empty, false when it doesn't
  /// hold the key at all. Anything else there, and a list at the top,
  /// which can't say, is [BodyDoesNotFitFields] at the top, since a path
  /// can't name a key holding `@`. So a reader can require the flag.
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
      // Before jsonDecode, which a site can slow to as much as the keys of
      // one object times each other by choosing keys whose hashes collide.
      refuseDeepNestingWideObjectsAndTooManyValues(text);
    } on FormatException {
      return const BodyNotJson();
    }
    final kept = keepJsonFields(
      text,
      fields,
      morePagesName: keepsWhetherMorePages ? morePagesName : null,
      keptText: replaceNonInterchangeCharacters,
      keepsNumber: _readsBack,
    );
    return switch (kept) {
      KeptAsText(:final text)
          when keepsWhetherMorePages && !_isWithinLimits(text) =>
        const BodyNotJson(),
      KeptAsText(:final text) => TextBody(text),
      NotOneJsonValue() => const BodyNotJson(),
      NotFitting(:final at) => BodyDoesNotFitFields(at),
    };
  }
}

/// A 2xx body a [KeepsJsonFields] rule kept none of. The request was
/// carried out: only its body is withheld.
sealed class BodyNotKept extends ResponseBody {
  const BodyNotKept();
}

/// The body wasn't one JSON value in UTF-8, or was past checked_json's
/// limits, or would be with [KeepsJsonFields.morePagesName] added: nested
/// too deep, an object of more than [jsonObjectKeyCountLimit] keys, or more
/// than [jsonValueCountLimit] values.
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

/// Whether checked_json reads [kept] back. Keeping fields never adds to a
/// body that was within its limits; adding [KeepsJsonFields.morePagesName]
/// can take one that was exactly at a limit past it.
bool _isWithinLimits(String kept) {
  try {
    refuseDeepNestingWideObjectsAndTooManyValues(kept);
    return true;
  } on FormatException {
    return false;
  }
}

/// Whether checked_json reads [n] back as written: not a whole number from
/// 2^53 up to 1e21 in size.
bool _readsBack(num n) {
  try {
    JsonValue.parse(n);
    return true;
  } on JsonFieldException {
    return false;
  }
}
