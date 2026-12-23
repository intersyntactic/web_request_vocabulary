import 'package:checked_json/checked_json.dart';
import 'package:is_account_vocabulary/is_account_vocabulary.dart';
import 'package:is_web_address_vocabulary/is_web_address_vocabulary.dart';

import 'refusal_boundary.dart';
import 'saved_and_built_files.dart';
import 'web.dart';
import 'wire.dart';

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

  /// [json] as the requests to send, each read as [decodeProposedRequest]
  /// reads one, which refuses a field it doesn't read and a granted redirect
  /// rule, since only a grant gives one. Its `path` may also be an object of
  /// a `template` and its `fills`, as [WebFetch.fromJson] reads one, and is
  /// filled here. Refused when it is empty, and at a request that is a GET.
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
            switch (decodeToolProposedRequest(item)) {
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
/// body to keep, or [WebFetch.toFile] to save it to a file instead. It has
/// no body or headers to carry words.
final class WebFetch {
  const WebFetch(
    Origin origin, {
    required BodyToKeep keep,
    WebPath path = WebPath.root,
    Account? account,
  }) : this._(origin, keep, path, account, null);

  /// A fetch whose body the driver saves to a file named by its sha256, as
  /// [ProposedRequest.fetchingToFile]. [keep] is [BodyToKeep.none].
  const WebFetch.toFile(
    Origin origin, {
    WebPath path = WebPath.root,
    Account? account,
  }) : this._(origin, BodyToKeep.none, path, account, const FileByHash());

  const WebFetch._(
    this.origin,
    this.keep,
    this.path,
    this.account,
    this.keepTo,
  );

  /// [json] as a fetch: `origin`, `path` and `keep`, `account`, which may
  /// be absent or null, and `keepTo`, which may be absent, is `"fileByHash"`
  /// when present, and needs `keep` to be `none`. `path` is a path, or an
  /// object of a `template` and the `fills` for its holes, each one path
  /// segment, which is filled here: a fetch holds and writes only the path
  /// it resolves to. Any other field, such as a body or headers, is refused
  /// rather than dropped.
  factory WebFetch.fromJson(JsonValue json) => readOrRefuse(
    json,
    DecodedValueKind.webFetch,
    () => json.asObject().strictly((r) {
      final origin = decodeOrigin(r.value('origin'));
      final path = decodePathOrFilledTemplate(r.value('path'));
      final account = r.parsedOrNull(
        'account',
        Account.parse,
        const WantedPhrase('an account'),
      );
      final keepJson = r.value('keep');
      final keep = decodeBodyToKeep(keepJson);
      final keepToJson = r.valueOrNull('keepTo');
      if (keepToJson == null) {
        return WebFetch(origin, path: path, account: account, keep: keep);
      }
      keepToJson.asParsed(
        (s) => s == _fileByHash ? const FileByHash() : null,
        const WantedPhrase('"fileByHash"'),
      );
      if (keep != BodyToKeep.none) {
        throw JsonFieldException.at(
          keepJson.path,
          const WantedPhrase('"none", since the body goes to a file'),
        );
      }
      return WebFetch.toFile(origin, path: path, account: account);
    }),
  );

  static const _fileByHash = 'fileByHash';

  final Origin origin;
  final WebPath path;

  /// Who it goes as; null goes under no account.
  final Account? account;
  final BodyToKeep keep;

  /// Where the body is saved instead, set only by [WebFetch.toFile].
  final FileByHash? keepTo;

  /// The GET this fetch sends.
  ProposedRequest get asRequest => switch (keepTo) {
    FileByHash() => ProposedRequest.fetchingToFile(
      origin,
      path: path,
      account: account,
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
    if (keepTo != null) 'keepTo': _fileByHash,
  };
}
