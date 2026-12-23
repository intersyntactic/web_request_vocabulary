import 'dart:convert';

import 'package:checked_json/checked_json.dart';
import 'package:is_account_vocabulary/is_account_vocabulary.dart';
import 'package:is_web_address_vocabulary/is_web_address_vocabulary.dart';

import 'built_bodies.dart';
import 'json_fields_to_keep.dart';
import 'refusal_boundary.dart';
import 'web.dart';
import 'word_text_and_saved_files.dart';

// Every public decoder takes a [JsonValue] and reads it through
// readOrRefuse, so a refusal is a JsonFieldException naming the field by
// its path from where the caller's read began, and never what it held.
// That path holds every key the caller's own reads named, so a caller
// reads to a decoder's input with keys its code writes, and an object
// keyed by the sender with decodedFields, which names fields by position.

// Method

Object? encodeMethod(Method method) => method.name;

Method decodeMethod(JsonValue json) => parsedOrRefuse(
  json,
  (s) => Method.values.asNameMap()[s],
  DecodedValueKind.method,
);

// ContentType

Object? encodeContentType(ContentType type) => type.value;

ContentType decodeContentType(JsonValue json) =>
    parsedOrRefuse(json, ContentType.parse, DecodedValueKind.contentType);

// RequestBody

Object? encodeRequestBody(RequestBody body) => {
  'text': body.text,
  'contentType': encodeContentType(body.contentType),
  if (body.builtBy case final builder?) 'builtBy': _encodeBuilder(builder),
};

/// A request body read back. With `builtBy`, it is a
/// [RequestBody.builtFrom]: its text no more than
/// [BuildsBody.largestSource] bytes in UTF-8.
RequestBody decodeRequestBody(JsonValue json) => readOrRefuse(
  json,
  DecodedValueKind.requestBody,
  () => json.asObject().strictly((r) {
    final textJson = r.value('text');
    final text = textJson.asString();
    final contentType = decodeContentType(r.value('contentType'));
    final builtByJson = r.valueOrNull('builtBy');
    if (builtByJson == null) return RequestBody(text, contentType);
    return RequestBody.builtFrom(
          text,
          builder: _decodeBuilder(builtByJson),
          contentType: contentType,
        ) ??
        (throw JsonFieldException.at(
          textJson.path,
          const WantedPhrase('text of at most 1048576 bytes in UTF-8'),
        ));
  }),
);

Map<String, Object?> _encodeBuilder(BodyBuilder builder) => {
  'name': builder.name,
  'version': builder.version,
};

/// A [BodyBuilder] read back: `name` and `version`, and nothing else.
BodyBuilder _decodeBuilder(JsonValue json) => json.asObject().strictly(
  (r) =>
      BodyBuilder.parse(name: r.string('name'), version: r.string('version')) ??
      (throw JsonFieldException.at(
        json.path,
        const WantedPhrase(
          'a builder name of lowercase words and a version major.minor.patch',
        ),
      )),
);

// ProposedRequest

Object? encodeProposedRequest(ProposedRequest request) => _proposedMap(request);

Map<String, Object?> _proposedMap(ProposedRequest request) => {
  'origin': encodeOrigin(request.origin),
  'method': encodeMethod(request.method),
  'path': encodeWebPath(request.path),
  'account': request.account == null ? null : encodeAccount(request.account!),
  if (request.body case final body?) 'body': encodeRequestBody(body),
  if (request.keep != BodyToKeep.none) 'keep': encodeBodyToKeep(request.keep),
  if (request.keepTo != null) 'keepTo': _KeepToName.fileByHash.name,
  if (request.readAs case final window?) 'readAs': encodeWordTextWindow(window),
};

/// The `keepTo` marker of a [FileByHash] on the wire.
enum _KeepToName { fileByHash }

Object? encodeWordTextWindow(WordTextWindow window) => {
  'offset': window.offset,
  'maxChars': window.maxChars,
  'readerVersion': window.readerVersion.value,
  'cutFrom': ?window.cutFrom?.hex,
};

/// A window read back: `cutFrom` may be absent, and nothing else.
WordTextWindow decodeWordTextWindow(JsonValue json) => readOrRefuse(
  json,
  DecodedValueKind.wordTextWindow,
  () => json.asObject().strictly(
    (r) =>
        WordTextWindow.of(
          offset: r.integer('offset'),
          maxChars: r.integer('maxChars'),
          readerVersion: r.parsed(
            'readerVersion',
            DocxModuleVersion.parse,
            _versionWanted,
          ),
          cutFrom: r.parsedOrNull('cutFrom', Sha256.parse, _sha256Wanted),
        ) ??
        (throw JsonFieldException.at(
          json.path,
          const WantedPhrase(
            'an offset of 0 or more and maxChars of 1 or more',
          ),
        )),
  ),
);

/// A proposal read back. Any field it doesn't read is refused, a grant's
/// `redirects` and `keeps` included: only the airlock grants, so a
/// proposal claiming a grant is forged.
ProposedRequest decodeProposedRequest(JsonValue json) => readOrRefuse(
  json,
  DecodedValueKind.proposedRequest,
  () => json.asObject().strictly(_proposedFrom),
);

/// A proposal as a tool's input holds one: as [decodeProposedRequest]
/// reads it, but with `path` read by [decodePathOrFilledTemplate].
ProposedRequest decodeToolProposedRequest(JsonValue json) => readOrRefuse(
  json,
  DecodedValueKind.proposedRequest,
  () => json.asObject().strictly(
    (r) => _proposedFrom(r, readPath: decodePathOrFilledTemplate),
  ),
);

/// [json] as a path: a string, or a template filled with its `fills`, each
/// read as one segment and keyed by the hole it fills. For a tool's input
/// only: a request holds and writes only the path it resolves to.
WebPath decodePathOrFilledTemplate(JsonValue json) => readOrRefuse(
  json,
  DecodedValueKind.pathOrTemplate,
  () => _pathOrFilledTemplate(json),
);

WebPath _pathOrFilledTemplate(JsonValue json) => switch (json) {
  JsonString() => decodeWebPath(json),
  JsonObject() => json.strictly((r) {
    final template = decodePathTemplate(r.value('template'));
    final fillsJson = r.value('fills');
    final fills = {
      for (final (:key, :value, where: _) in fillsJson.asObject().decodedFields(
        decodePathSegment,
      ))
        key: value,
    };
    return template.fill(fills) ??
        (throw JsonFieldException.at(
          fillsJson.path,
          const WantedPhrase("one fill for each of the template's holes"),
        ));
  }),
  JsonList() ||
  JsonNumber() ||
  JsonBoolean() ||
  JsonNull() => throw JsonFieldException.at(
    json.path,
    DecodedValueKind.pathOrTemplate.phrase,
  ),
};

// GrantedRequest

Object? encodeGrantedRequest(GrantedRequest request) => {
  ..._proposedMap(request.proposed),
  'redirects': encodeRedirectRule(request.redirects),
  'keeps': encodeResponseBodyRule(request.keeps),
  if (request.savesToFile case final saves?)
    'savesToFile': encodeSavesBodyToFile(saves),
  if (request.readsWordText case final reads?)
    'readsWordText': encodeReadsWordText(reads),
  if (request.buildsBody case final builds?)
    'buildsBody': encodeBuildsBody(builds),
};

/// A granted request read back, as a driver's service receives it: the
/// proposed fields, a required `redirects` rule, which, when it stays
/// under a prefix, covers the request itself, and a required `keeps` rule,
/// which keeps JSON fields only of a request that keeps text. A request
/// with `keepTo` needs `savesToFile` and one with `readAs` needs
/// `readsWordText`, each with the `wholeBody` rule; one whose body has
/// `builtBy` needs `buildsBody`, with the `none` redirect rule. Each is
/// refused on any other request.
GrantedRequest decodeGrantedRequest(JsonValue json) => readOrRefuse(
  json,
  DecodedValueKind.grantedRequest,
  () => json.asObject().strictly((r) {
    final redirectsJson = r.value('redirects');
    final keepsJson = r.value('keeps');
    final redirects = decodeRedirectRule(redirectsJson);
    final keeps = decodeResponseBodyRule(keepsJson);
    final proposed = _proposedFrom(r);
    final savesJson = r.valueOrNull('savesToFile');
    final readsJson = r.valueOrNull('readsWordText');
    final buildsJson = r.valueOrNull('buildsBody');
    if (buildsJson != null) {
      return _sendingBuiltBody(
        proposed,
        (redirects, redirectsJson),
        (keeps, keepsJson),
        buildsJson,
        savesJson ?? readsJson,
      );
    }
    if (proposed.body?.builtBy != null) {
      throw JsonFieldException.at(
        json.path,
        const WantedPhrase('a grant with buildsBody, for a built body'),
      );
    }
    if (savesJson != null || readsJson != null) {
      if (keeps != const KeepsWholeBody()) {
        throw JsonFieldException.at(
          keepsJson.path,
          const WantedPhrase('the wholeBody rule'),
        );
      }
      if (savesJson != null && readsJson != null) {
        throw JsonFieldException.at(
          readsJson.path,
          const WantedPhrase('absent, since this grant saves to a file'),
        );
      }
    }
    final granted = switch ((savesJson, readsJson)) {
      (final saves?, _) =>
        GrantedRequest.savingToFile(
              proposed,
              redirects,
              saves: _decodeSaves(saves),
            ) ??
            _refusedGrant(saves, redirectsJson, proposed.keepTo == null),
      (_, final reads?) =>
        GrantedRequest.readingWordText(
              proposed,
              redirects,
              reads: _decodeReads(reads),
            ) ??
            _refusedGrant(reads, redirectsJson, !_readsFits(proposed, reads)),
      (null, null) when proposed.keepTo != null || proposed.readAs != null =>
        throw JsonFieldException.at(
          json.path,
          proposed.keepTo != null
              ? const WantedPhrase(
                  'a grant with savesToFile, for a request with keepTo',
                )
              : const WantedPhrase(
                  'a grant with readsWordText, for a request with readAs',
                ),
        ),
      (null, null) => GrantedRequest.under(proposed, redirects, keeps: keeps),
    };
    if (granted != null) return granted;
    // Names the rule under() refused, for whoever reads the message.
    if (keeps.pairsWith(proposed.keep)) {
      throw JsonFieldException.at(
        redirectsJson.path,
        const WantedPhrase('a rule this request can be granted under'),
      );
    }
    throw JsonFieldException.at(
      keepsJson.path,
      const WantedPhrase('a rule this request can be granted under'),
    );
  }),
);

/// The proposed fields [r] holds, its `path` read by [readPath]. `method`,
/// `path` and `keep` may be absent; `account` and `body` may be absent or
/// null.
ProposedRequest _proposedFrom(
  RecordingJsonReader r, {
  WebPath Function(JsonValue) readPath = decodeWebPath,
}) {
  final origin = decodeOrigin(r.value('origin'));
  final method = r.has('method') ? decodeMethod(r.value('method')) : Method.get;
  final path = r.has('path') ? readPath(r.value('path')) : WebPath.root;
  final account = r.parsedOrNull(
    'account',
    Account.parse,
    const WantedPhrase('an account'),
  );
  final bodyJson = r.valueOrNull('body');
  final body = bodyJson == null ? null : decodeRequestBody(bodyJson);
  final keepJson = r.valueOrNull('keep');
  final keep = keepJson == null ? BodyToKeep.none : decodeBodyToKeep(keepJson);
  final keepToJson = r.valueOrNull('keepTo');
  final readAsJson = r.valueOrNull('readAs');
  if (keepToJson != null || readAsJson != null) {
    if (bodyJson != null) {
      throw JsonFieldException.at(
        bodyJson.path,
        const WantedPhrase('absent, since a GET carries no body'),
      );
    }
    if (keepToJson != null) {
      return _fetchToFile(
        origin,
        path,
        account,
        method,
        (keep, keepJson),
        keepToJson,
        readAsJson,
      );
    }
    if (readAsJson != null) {
      return _readingWordText(origin, path, account, method, (
        keep,
        keepJson,
      ), readAsJson);
    }
  }
  switch (method.changing) {
    case final changing?:
      return ProposedRequest.change(
        origin,
        method: changing,
        path: path,
        account: account,
        body: body,
        keep: keep,
      );
    case null:
      if (bodyJson != null) {
        throw JsonFieldException.at(
          bodyJson.path,
          const WantedPhrase('absent, since a GET carries no body'),
        );
      }
      return ProposedRequest.get(
        origin,
        path: path,
        account: account,
        keep: keep,
      );
  }
}

/// Names what a dedicated grant refused: its own consent field when
/// [consentDoesNotFit], otherwise the redirect rule.
Never _refusedGrant(
  JsonValue consent,
  JsonValue redirectsJson,
  bool consentDoesNotFit,
) {
  if (consentDoesNotFit) {
    throw JsonFieldException.at(
      consent.path,
      const WantedPhrase('consent that fits this request'),
    );
  }
  throw JsonFieldException.at(
    redirectsJson.path,
    const WantedPhrase('a rule this request can be granted under'),
  );
}

/// A [GrantedRequest.sendingBuiltBody] read back, refusing at the field
/// that doesn't fit: another grant's consent, a redirect rule other than
/// `none`, a `keeps` rule that doesn't pair with the request, or consent
/// that doesn't cover it.
GrantedRequest _sendingBuiltBody(
  ProposedRequest proposed,
  (RedirectRule, JsonValue) redirects,
  (ResponseBodyRule, JsonValue) keeps,
  JsonValue buildsJson,
  JsonValue? otherConsentJson,
) {
  final (redirectRule, redirectsJson) = redirects;
  final (bodyRule, keepsJson) = keeps;
  if (otherConsentJson != null) {
    throw JsonFieldException.at(
      otherConsentJson.path,
      const WantedPhrase('absent, since this grant sends a built body'),
    );
  }
  final builds = _decodeBuilds(buildsJson);
  if (redirectRule != const FollowsNoRedirect()) {
    throw JsonFieldException.at(
      redirectsJson.path,
      const WantedPhrase('the none rule, for a grant that sends a built body'),
    );
  }
  if (!bodyRule.pairsWith(proposed.keep)) {
    throw JsonFieldException.at(
      keepsJson.path,
      const WantedPhrase('a rule this request can be granted under'),
    );
  }
  return GrantedRequest.sendingBuiltBody(
        proposed,
        redirectRule,
        builds: builds,
        keeps: bodyRule,
      ) ??
      (throw JsonFieldException.at(
        buildsJson.path,
        const WantedPhrase('consent that fits this request'),
      ));
}

/// Whether [proposed] has a window that [reads] covers.
bool _readsFits(ProposedRequest proposed, JsonValue reads) =>
    switch (proposed.readAs) {
      final window? => _decodeReads(reads).covers(window),
      null => false,
    };

// SavesBodyToFile and ReadsWordText

Object? encodeSavesBodyToFile(SavesBodyToFile saves) => {
  'mostBytes': saves.mostBytes,
};

/// A rule's consent to save a body to a file, read back: `mostBytes`, 1 to
/// 16 MiB, and nothing else.
SavesBodyToFile decodeSavesBodyToFile(JsonValue json) => readOrRefuse(
  json,
  DecodedValueKind.savesBodyToFile,
  () => _decodeSaves(json),
);

Object? encodeReadsWordText(ReadsWordText reads) => {
  'mostChars': reads.mostChars,
  'readerVersion': reads.readerVersion.value,
};

/// A rule's consent to keep Word text, read back: `mostChars`, 1 to
/// 1,000,000, and `readerVersion`, and nothing else.
ReadsWordText decodeReadsWordText(JsonValue json) => readOrRefuse(
  json,
  DecodedValueKind.readsWordText,
  () => _decodeReads(json),
);

Object? encodeBuildsBody(BuildsBody builds) => {
  'builder': _encodeBuilder(builds.builder),
  'sends': encodeContentType(builds.sends),
  'method': encodeMethod(builds.method.method),
  'mostSourceBytes': builds.mostSourceBytes,
};

/// A rule's consent to send a built body, read back: `builder`, `sends`,
/// a `method` that changes something, and `mostSourceBytes`, 1 to
/// 1048576, and nothing else.
BuildsBody decodeBuildsBody(JsonValue json) =>
    readOrRefuse(json, DecodedValueKind.buildsBody, () => _decodeBuilds(json));

BuildsBody _decodeBuilds(JsonValue json) => json.asObject().strictly((r) {
  final builder = _decodeBuilder(r.value('builder'));
  final sends = decodeContentType(r.value('sends'));
  final methodJson = r.value('method');
  final method =
      decodeMethod(methodJson).changing ??
      (throw JsonFieldException.at(
        methodJson.path,
        const WantedPhrase('a method that changes something'),
      ));
  final most = r.value('mostSourceBytes');
  return BuildsBody.of(
        builder: builder,
        sends: sends,
        method: method,
        mostSourceBytes: most.asInteger(),
      ) ??
      (throw JsonFieldException.at(
        most.path,
        const WantedPhrase('a whole number from 1 to 1048576'),
      ));
});

SavesBodyToFile _decodeSaves(JsonValue json) => json.asObject().strictly((r) {
  final most = r.value('mostBytes');
  return SavesBodyToFile.upTo(most.asInteger()) ??
      (throw JsonFieldException.at(
        most.path,
        const WantedPhrase('a whole number from 1 to 16777216'),
      ));
});

ReadsWordText _decodeReads(JsonValue json) => json.asObject().strictly((r) {
  final most = r.value('mostChars');
  return ReadsWordText.upTo(
        most.asInteger(),
        readerVersion: r.parsed(
          'readerVersion',
          DocxModuleVersion.parse,
          _versionWanted,
        ),
      ) ??
      (throw JsonFieldException.at(
        most.path,
        const WantedPhrase('a whole number from 1 to 1000000'),
      ));
});

/// A [ProposedRequest.fetchingToFile] read back: a GET keeping nothing,
/// with no `readAs`.
ProposedRequest _fetchToFile(
  Origin origin,
  WebPath path,
  Account? account,
  Method method,
  (BodyToKeep, JsonValue?) keep,
  JsonValue keepToJson,
  JsonValue? readAsJson,
) {
  final (kept, keptJson) = keep;
  if (readAsJson != null) {
    throw JsonFieldException.at(
      readAsJson.path,
      const WantedPhrase(
        'absent, since a request saved to a file keeps no text',
      ),
    );
  }
  if (method != Method.get) {
    throw JsonFieldException.at(
      keepToJson.path,
      const WantedPhrase('absent, since only a GET saves to a file'),
    );
  }
  keepToJson.asParsed(
    (s) => _KeepToName.values.asNameMap()[s],
    const WantedPhrase('"fileByHash"'),
  );
  if (keptJson != null && kept != BodyToKeep.none) {
    throw JsonFieldException.at(
      keptJson.path,
      const WantedPhrase(
        'absent, since a request saved to a file keeps nothing',
      ),
    );
  }
  return ProposedRequest.fetchingToFile(origin, path: path, account: account);
}

/// A [ProposedRequest.readingWordText] read back: a GET keeping text.
ProposedRequest _readingWordText(
  Origin origin,
  WebPath path,
  Account? account,
  Method method,
  (BodyToKeep, JsonValue?) keep,
  JsonValue readAsJson,
) {
  final (kept, keptJson) = keep;
  if (method != Method.get) {
    throw JsonFieldException.at(
      readAsJson.path,
      const WantedPhrase('absent, since only a GET reads a document'),
    );
  }
  if (keptJson != null && kept != BodyToKeep.none) {
    throw JsonFieldException.at(
      keptJson.path,
      const WantedPhrase('absent, since only the window is kept'),
    );
  }
  return ProposedRequest.readingWordText(
    origin,
    path: path,
    account: account,
    window: decodeWordTextWindow(readAsJson),
  );
}

// RedirectRule

/// The `rule` marker of a [RedirectRule] on the wire.
enum _RedirectRuleName { none, stayUnder, to, toAnyPublicSite }

Object? encodeRedirectRule(RedirectRule rule) => switch (rule) {
  FollowsNoRedirect() => {'rule': _RedirectRuleName.none.name},
  RedirectsStayUnder(:final under) => {
    'rule': _RedirectRuleName.stayUnder.name,
    'under': encodeAddressPrefix(under),
  },
  // Sorted, so one set of sites has one encoding.
  RedirectsTo(:final sites) => {
    'rule': _RedirectRuleName.to.name,
    'to': [
      for (final site
          in sites.toList()
            ..sort((a, b) => a.toString().compareTo(b.toString())))
        encodeOrigin(site.origin),
    ],
  },
  RedirectsToAnyPublicSite() => {
    'rule': _RedirectRuleName.toAnyPublicSite.name,
  },
};

/// A redirect rule read back. A field its rule doesn't read is refused.
RedirectRule decodeRedirectRule(JsonValue json) => readOrRefuse(
  json,
  DecodedValueKind.redirectRule,
  () => json.asObject().strictly(
    (r) => switch (r.oneOf('rule', _RedirectRuleName.values, (n) => n.name)) {
      _RedirectRuleName.none => const FollowsNoRedirect(),
      _RedirectRuleName.stayUnder => RedirectsStayUnder(
        decodeAddressPrefix(r.value('under')),
      ),
      _RedirectRuleName.to => _redirectsTo(r.value('to')),
      _RedirectRuleName.toAnyPublicSite => const RedirectsToAnyPublicSite(),
    },
  ),
);

/// The sites of a `to` rule: a non-empty list of https sites, none named
/// twice, so one set of sites is read from one spelling of it.
RedirectsTo _redirectsTo(JsonValue json) {
  final sites = <HttpsOrigin>{};
  for (final site in json.asList()) {
    final https =
        HttpsOrigin.of(decodeOrigin(site)) ??
        (throw JsonFieldException.at(
          site.path,
          const WantedPhrase('an https site'),
        ));
    if (!sites.add(https)) {
      throw JsonFieldException.at(
        site.path,
        const WantedPhrase('a site not listed before'),
      );
    }
  }
  return RedirectsTo.of(sites) ??
      (throw JsonFieldException.at(
        json.path,
        const WantedPhrase('a list of one site or more'),
      ));
}

// BodyToKeep

Object? encodeBodyToKeep(BodyToKeep keep) => keep.name;

BodyToKeep decodeBodyToKeep(JsonValue json) => parsedOrRefuse(
  json,
  (s) => BodyToKeep.values.asNameMap()[s],
  DecodedValueKind.bodyToKeep,
);

// ResponseBodyRule

/// The `rule` marker of a [ResponseBodyRule] on the wire.
enum _BodyRuleName { wholeBody, jsonFields }

Object? encodeResponseBodyRule(ResponseBodyRule rule) => switch (rule) {
  KeepsWholeBody() => {'rule': _BodyRuleName.wholeBody.name},
  KeepsJsonFields(:final fields, :final keepsWhetherMorePages) => {
    'rule': _BodyRuleName.jsonFields.name,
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

/// A response body rule read back. A field its rule doesn't read is
/// refused, and so is `morePages` written as anything but `true`.
ResponseBodyRule decodeResponseBodyRule(JsonValue json) => readOrRefuse(
  json,
  DecodedValueKind.responseBodyRule,
  () => json.asObject().strictly(
    (r) => switch (r.oneOf('rule', _BodyRuleName.values, (n) => n.name)) {
      _BodyRuleName.wholeBody => const KeepsWholeBody(),
      _BodyRuleName.jsonFields => KeepsJsonFields(
        _fields(r.value('fields')),
        keepsWhetherMorePages: _keepsWhetherMorePages(r),
      ),
    },
  ),
);

/// Whether [r]'s rule keeps the `@morePages` flag: written only when true,
/// so one rule has one encoding.
bool _keepsWhetherMorePages(RecordingJsonReader r) {
  if (!r.has('morePages')) return false;
  final flag = r.value('morePages');
  if (flag case JsonBoolean(value: true)) return true;
  throw JsonFieldException.at(flag.path, const WantedPhrase('true, or absent'));
}

/// A non-empty object of names, each holding `true` or nested fields. Its
/// keys are the sender's, so a refusal names a field by its position.
JsonFieldsToKeep _fields(JsonValue json) =>
    JsonFieldsToKeep.of({
      for (final (:where, :key, :value) in json.asObject().decodedFields(
        _keptValue,
      ))
        JsonFieldName.parse(key) ??
                (throw JsonFieldException.at(
                  where,
                  const WantedPhrase(
                    'a field name that is not empty and holds no "@"',
                  ),
                )):
            value,
    }) ??
    (throw JsonFieldException.at(
      json.path,
      const WantedPhrase('an object of one field or more'),
    ));

/// `true` for a scalar, or an object of nested fields.
KeptJsonValue _keptValue(JsonValue json) => switch (json) {
  JsonBoolean(value: true) => const KeptScalar(),
  JsonObject() => _fields(json),
  JsonBoolean() ||
  JsonList() ||
  JsonString() ||
  JsonNumber() ||
  JsonNull() => throw JsonFieldException.at(
    json.path,
    const WantedPhrase('true or an object of fields'),
  ),
};

// JsonPath

/// Each key as a string and each list position as an int.
Object? encodeJsonPath(JsonPath path) => [
  for (final step in path.steps)
    switch (step) {
      JsonKey(:final name) => name.value,
      JsonIndex(:final index) => index,
    },
];

/// A list of keys and positions as [encodeJsonPath] writes it.
JsonPath decodeJsonPath(JsonValue json) => readOrRefuse(
  json,
  DecodedValueKind.jsonPath,
  () => JsonPath([for (final step in json.asList()) _jsonPathStep(step)]),
);

/// A string as a key, a whole number as a position; anything else is
/// refused.
JsonPathStep _jsonPathStep(JsonValue json) => switch (json) {
  JsonString() => JsonKey(
    json.asParsed(
      JsonFieldName.parse,
      const WantedPhrase('a key that is not empty and holds no "@"'),
    ),
  ),
  JsonNumber() =>
    JsonIndex.of(json.asInteger()) ??
        (throw JsonFieldException.at(
          json.path,
          const WantedPhrase('a position, 0 or more'),
        )),
  JsonObject() ||
  JsonList() ||
  JsonBoolean() ||
  JsonNull() => throw JsonFieldException.at(
    json.path,
    const WantedPhrase('a key or a position'),
  ),
};

// ResponseBody

/// The `kind` marker of a [ResponseBody] on the wire.
enum _ResponseBodyKind {
  none,
  text,
  bytes,
  notJson,
  doesNotFitFields,
  tooLargeToRecord,
}

Object? encodeResponseBody(ResponseBody body) => switch (body) {
  NoBody() => {'kind': _ResponseBodyKind.none.name},
  TextBody(:final text) => {'kind': _ResponseBodyKind.text.name, 'text': text},
  BytesBody(:final bytes) => {
    'kind': _ResponseBodyKind.bytes.name,
    'base64': base64Encode(bytes),
  },
  BodyNotJson() => {'kind': _ResponseBodyKind.notJson.name},
  BodyDoesNotFitFields(:final at) => {
    'kind': _ResponseBodyKind.doesNotFitFields.name,
    'at': encodeJsonPath(at),
  },
  BodyTooLargeToRecord() => {'kind': _ResponseBodyKind.tooLargeToRecord.name},
};

/// A response body read back. A field its kind doesn't read is refused.
ResponseBody decodeResponseBody(JsonValue json) => readOrRefuse(
  json,
  DecodedValueKind.responseBody,
  () => json.asObject().strictly(
    (r) => switch (r.oneOf('kind', _ResponseBodyKind.values, (k) => k.name)) {
      _ResponseBodyKind.none => const NoBody(),
      _ResponseBodyKind.text => TextBody(r.string('text')),
      // base64Decode's FormatException holds the text; parsed drops it.
      _ResponseBodyKind.bytes => BytesBody(
        r.parsed('base64', base64Decode, const WantedPhrase('base64')),
      ),
      _ResponseBodyKind.notJson => const BodyNotJson(),
      _ResponseBodyKind.doesNotFitFields => BodyDoesNotFitFields(
        decodeJsonPath(r.value('at')),
      ),
      _ResponseBodyKind.tooLargeToRecord => const BodyTooLargeToRecord(),
    },
  ),
);

// WebResponse

/// The `outcome` marker of a [WebResponse] on the wire.
enum _Outcome { successful, redirectNotFollowed, unsuccessful }

Object? encodeWebResponse(WebResponse response) => {
  ...switch (response) {
    SuccessfulResponse(
      :final created,
      :final body,
      :final savedFile,
      :final wordTextCut,
      :final builtBody,
    ) =>
      {
        'outcome': _Outcome.successful.name,
        'created': ?created?.value,
        if (body is! NoBody) 'body': encodeResponseBody(body),
        if (savedFile case final file?)
          'savedFile': {
            'sha256': file.sha256.hex,
            'sizeInBytes': file.sizeInBytes,
            'contentType': ?file.contentType?.value,
          },
        if (wordTextCut case final cut?)
          'wordTextCut': {
            'sha256': cut.sha256.hex,
            'totalChars': cut.totalChars,
            'start': cut.start,
          },
        if (builtBody case final built?) 'builtBody': _encodeBuilt(built),
      },
    RedirectNotFollowedResponse(:final notFollowed, :final builtBody) => {
      'outcome': _Outcome.redirectNotFollowed.name,
      'notFollowed': encodeRedirectNotFollowed(notFollowed),
      if (builtBody case final built?) 'builtBody': _encodeBuilt(built),
    },
    UnsuccessfulResponse(:final refusedBecause, :final builtBody) => {
      'outcome': _Outcome.unsuccessful.name,
      'refusedBecause': ?refusedBecause,
      if (builtBody case final built?) 'builtBody': _encodeBuilt(built),
    },
  },
  'status': response.status.code,
  if (response.redirects.isNotEmpty)
    'redirects': [for (final site in response.redirects) encodeOrigin(site)],
};

/// A response read back. A field its outcome doesn't read is refused, and
/// so is a status outside the range its outcome allows.
WebResponse decodeWebResponse(JsonValue json) => readOrRefuse(
  json,
  DecodedValueKind.webResponse,
  () => json.asObject().strictly((r) {
    final outcome = r.oneOf('outcome', _Outcome.values, (o) => o.name);
    final statusJson = r.value('status');
    final status = ResponseStatus.parse(statusJson.asInteger());
    final redirects = switch (r.valueOrNull('redirects')) {
      final list? => [for (final site in list.asList()) decodeOrigin(site)],
      null => const <Origin>[],
    };
    return switch (outcome) {
      _Outcome.successful => _successful(r, switch (status) {
        final SuccessfulStatus s => s,
        RedirectStatus() ||
        UnsuccessfulStatus() ||
        null => throw JsonFieldException.at(
          statusJson.path,
          const WantedPhrase('a 2xx status'),
        ),
      }, redirects),
      _Outcome.redirectNotFollowed => RedirectNotFollowedResponse(
        switch (status) {
          final RedirectStatus s => s,
          SuccessfulStatus() ||
          UnsuccessfulStatus() ||
          null => throw JsonFieldException.at(
            statusJson.path,
            const WantedPhrase('a 3xx status'),
          ),
        },
        decodeRedirectNotFollowed(r.value('notFollowed')),
        redirects: redirects,
        builtBody: _builtOrNull(r),
      ),
      _Outcome.unsuccessful => UnsuccessfulResponse(
        switch (status) {
          final UnsuccessfulStatus s => s,
          SuccessfulStatus() ||
          RedirectStatus() ||
          null => throw JsonFieldException.at(
            statusJson.path,
            const WantedPhrase('a 1xx, 4xx or 5xx status'),
          ),
        },
        refusedBecause: r.stringOrNull('refusedBecause'),
        redirects: redirects,
        builtBody: _builtOrNull(r),
      ),
    };
  }),
);

/// A 2xx response's own fields: `created`, `body` and `builtBody`, or
/// `savedFile` alone, or `wordTextCut` with an optional text `body`.
SuccessfulResponse _successful(
  RecordingJsonReader r,
  SuccessfulStatus status,
  List<Origin> redirects,
) {
  if (r.valueOrNull('savedFile') case final fileJson?) {
    return SuccessfulResponse.savedToFile(
      status,
      fileJson.asObject().strictly((f) {
        final size = f.value('sizeInBytes');
        return SavedFile.of(
              sha256: f.parsed('sha256', Sha256.parse, _sha256Wanted),
              sizeInBytes: size.asInteger(),
              contentType: f.parsedOrNull(
                'contentType',
                ContentType.parse,
                const WantedPhrase('a media type'),
              ),
            ) ??
            (throw JsonFieldException.at(
              size.path,
              const WantedPhrase('a whole number from 0 to 16777216'),
            ));
      }),
      redirects: redirects,
    );
  }
  final bodyJson = r.valueOrNull('body');
  final body = bodyJson == null ? const NoBody() : decodeResponseBody(bodyJson);
  if (r.valueOrNull('wordTextCut') case final cutJson?) {
    final cut = _decodeCut(cutJson);
    if (bodyJson == null) {
      return SuccessfulResponse.cutFromWordDocument(
        status,
        cut,
        redirects: redirects,
      );
    }
    return switch (body) {
      final TextBody text => SuccessfulResponse.cutFromWordDocument(
        status,
        cut,
        text: text,
        redirects: redirects,
      ),
      BodyTooLargeToRecord() => SuccessfulResponse.cutTooLargeToRecord(
        status,
        cut,
        redirects: redirects,
      ),
      NoBody() || BytesBody() || BodyNotKept() => throw JsonFieldException.at(
        bodyJson.path,
        const WantedPhrase('a text body, one too large to record, or absent'),
      ),
    };
  }
  return SuccessfulResponse(
    status,
    created: r.parsedOrNull(
      'created',
      CreatedId.parse,
      const WantedPhrase('a created id'),
    ),
    body: body,
    redirects: redirects,
    builtBody: _builtOrNull(r),
  );
}

Map<String, Object?> _encodeBuilt(BuiltBody built) => {
  'sha256': built.sha256.hex,
  'sizeInBytes': built.sizeInBytes,
  'builder': _encodeBuilder(built.builder),
};

/// The [BuiltBody] [r] holds under `builtBody`, or null when it holds none.
BuiltBody? _builtOrNull(RecordingJsonReader r) {
  final json = r.valueOrNull('builtBody');
  if (json == null) return null;
  return json.asObject().strictly((b) {
    final size = b.value('sizeInBytes');
    return BuiltBody.of(
          sha256: b.parsed('sha256', Sha256.parse, _sha256Wanted),
          sizeInBytes: size.asInteger(),
          builder: _decodeBuilder(b.value('builder')),
        ) ??
        (throw JsonFieldException.at(
          size.path,
          const WantedPhrase('a whole number, 0 or more'),
        ));
  });
}

/// A [WordTextCut] read back: `start` is required, and from 0 to
/// `totalChars`.
WordTextCut _decodeCut(JsonValue json) => json.asObject().strictly((c) {
  final start = c.value('start');
  return WordTextCut.of(
        sha256: c.parsed('sha256', Sha256.parse, _sha256Wanted),
        totalChars: c.integer('totalChars'),
        start: start.asInteger(),
      ) ??
      (throw JsonFieldException.at(
        start.path,
        const WantedPhrase('a whole number from 0 to totalChars'),
      ));
});

const _sha256Wanted = WantedPhrase('a sha256 in lowercase hex');
const _versionWanted = WantedPhrase('a version, major.minor.patch');

// RedirectNotFollowed

Object? encodeRedirectNotFollowed(RedirectNotFollowed notFollowed) =>
    switch (notFollowed) {
      HopRefused(:final why, :final to) => {
        'why': why.name,
        'to': encodeOrigin(to),
      },
      NoHop(:final why) => {'why': why.name},
    };

/// Why a redirect was not followed, read back: `to` is required when a
/// hop was refused, and refused when there was no hop.
RedirectNotFollowed decodeRedirectNotFollowed(JsonValue json) => readOrRefuse(
  json,
  DecodedValueKind.redirectNotFollowed,
  () => json.asObject().strictly(
    (r) => switch (r.oneOf('why', _whyNotFollowed, (w) => w.why.name)) {
      _NoHopReason(:final why) => NoHop(why),
      _HopRefusedReason(:final why) => HopRefused(
        why,
        to: decodeOrigin(r.value('to')),
      ),
    },
  ),
);

/// A reason a redirect was not followed, of either kind, so `why` is read
/// with one [RecordingJsonReader.oneOf] that lists every reason.
sealed class _WhyNotFollowed {
  const _WhyNotFollowed();

  Enum get why;
}

final class _NoHopReason extends _WhyNotFollowed {
  const _NoHopReason(this.why);

  @override
  final WhyNoHop why;
}

final class _HopRefusedReason extends _WhyNotFollowed {
  const _HopRefusedReason(this.why);

  @override
  final WhyHopRefused why;
}

final _whyNotFollowed = [
  for (final why in WhyNoHop.values) _NoHopReason(why),
  for (final why in WhyHopRefused.values) _HopRefusedReason(why),
];
