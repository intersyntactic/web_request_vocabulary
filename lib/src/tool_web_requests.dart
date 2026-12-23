import 'package:checked_json/checked_json.dart';
import 'package:is_account_vocabulary/is_account_vocabulary.dart';
import 'package:is_web_address_vocabulary/is_web_address_vocabulary.dart';

import 'refusal_boundary.dart';
import 'web.dart';
import 'wire.dart';
import 'word_text_and_saved_files.dart';

/// Requests a tool asks to send that change something: at least one, and
/// none a GET, since a GET is a [WebFetch].
final class ChangingRequests {
  ChangingRequests._(List<ProposedRequest> requests)
    : requests = List.unmodifiable(requests);

  /// [requests], or null when there are none or one of them is a GET.
  static ChangingRequests? of(List<ProposedRequest> requests) =>
      requests.isEmpty || requests.any((r) => r.method.changing == null)
      ? null
      : ChangingRequests._(requests);

  /// [json] as the requests to send, each read by [decodeProposedRequest],
  /// which refuses a field it doesn't read and a granted redirect rule,
  /// since only a grant gives one. Refused when it is empty, and at a
  /// request that is a GET.
  factory ChangingRequests.fromJson(JsonValue json) =>
      readOrRefuse(json, DecodedValueKind.changingRequests, () {
        final items = json.asList();
        if (items.isEmpty) {
          throw JsonFieldException.at(
            json.path,
            const WantedPhrase('a list of one request or more'),
          );
        }
        final requests = <ProposedRequest>[
          for (final item in items)
            switch (decodeProposedRequest(item)) {
              ProposedRequest(:final method) when method.changing == null =>
                throw JsonFieldException.at(
                  item.path,
                  const WantedPhrase(
                    'a request that changes something, since a GET is a fetch',
                  ),
                ),
              final request => request,
            },
        ];
        return ChangingRequests._(requests);
      });

  final List<ProposedRequest> requests;

  Object? toJson() => [for (final r in requests) encodeProposedRequest(r)];
}

/// A GET a tool asks for: where to, as whom, and what of the response's
/// body to keep. It has no body or headers to carry words.
final class WebFetch {
  const WebFetch(
    Origin origin, {
    required BodyToKeep keep,
    WebPath path = WebPath.root,
    Account? account,
  }) : this._(origin, keep, path, account, null);

  /// A fetch of a Word document keeping only [window] of its text, as
  /// [ProposedRequest.readingWordText]. [keep] is [BodyToKeep.none].
  const WebFetch.readingWordText(
    Origin origin, {
    required WordTextWindow window,
    WebPath path = WebPath.root,
    Account? account,
  }) : this._(origin, BodyToKeep.none, path, account, window);

  const WebFetch._(
    this.origin,
    this.keep,
    this.path,
    this.account,
    this.readAs,
  );

  /// [json] as a fetch: `origin`, `path` and `keep`, `account`, which may
  /// be absent or null, and `readAs`, which may be absent and needs `keep`
  /// to be `none`. `path` is a path, or an object of a `template` and the
  /// `fills` for its holes, each one path segment, which is filled here: a
  /// fetch holds and writes only the path it resolves to. Any other field, such as a body or headers, is refused
  /// rather than dropped.
  factory WebFetch.fromJson(JsonValue json) => readOrRefuse(
    json,
    DecodedValueKind.webFetch,
    () => json.asObject().strictly((r) {
      final origin = decodeOrigin(r.value('origin'));
      final path = _pathOrFilledTemplate(r.value('path'));
      final account = r.parsedOrNull(
        'account',
        Account.parse,
        const WantedPhrase('an account'),
      );
      final keepJson = r.value('keep');
      final keep = decodeBodyToKeep(keepJson);
      final readAsJson = r.valueOrNull('readAs');
      if (readAsJson == null) {
        return WebFetch(origin, path: path, account: account, keep: keep);
      }
      if (keep != BodyToKeep.none) {
        throw JsonFieldException.at(
          keepJson.path,
          const WantedPhrase('"none", since only the window is kept'),
        );
      }
      return WebFetch.readingWordText(
        origin,
        path: path,
        account: account,
        window: decodeWordTextWindow(readAsJson),
      );
    }),
  );

  final Origin origin;
  final WebPath path;

  /// Who it goes as; null goes under no account.
  final Account? account;
  final BodyToKeep keep;

  /// Which of a Word document's text is kept, set only by
  /// [WebFetch.readingWordText].
  final WordTextWindow? readAs;

  /// The GET this fetch sends.
  ProposedRequest get asRequest => switch (readAs) {
    final window? => ProposedRequest.readingWordText(
      origin,
      path: path,
      account: account,
      window: window,
    ),
    null => ProposedRequest.get(
      origin,
      path: path,
      account: account,
      keep: keep,
    ),
  };

  Object? toJson() => {
    'origin': encodeOrigin(origin),
    'path': encodeWebPath(path),
    'account': switch (account) {
      final account? => encodeAccount(account),
      null => null,
    },
    'keep': encodeBodyToKeep(keep),
    if (readAs case final window?) 'readAs': encodeWordTextWindow(window),
  };
}

/// [json] as a path: a string, or a template filled with its `fills`, each
/// read as one segment and keyed by the hole it fills.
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
    const WantedPhrase('a path, or a template and its fills'),
  ),
};
