import 'dart:convert';

import 'package:checked_json/checked_json.dart';
import 'package:is_account_vocabulary/is_account_vocabulary.dart';
import 'package:is_media_type/is_media_type.dart';
import 'package:is_web_address_vocabulary/is_web_address_vocabulary.dart';
import 'package:is_web_request_vocabulary/is_web_request_vocabulary.dart';
import 'package:test/test.dart';

/// [json] as the `input` field of an action, so a refusal's path starts
/// at `input`, as an action's reader sees it.
JsonValue _input(Object? json) =>
    JsonObject.of({'input': jsonDecode(jsonEncode(json))}).value('input');

Matcher _refusedAt(String path, String wanted) => throwsA(
  isA<JsonFieldException>()
      .having((e) => '${e.path}', 'path', path)
      .having((e) => e.wanted, 'wanted', wanted),
);

void main() {
  final graph = Origin.parse('https://graph.microsoft.com')!;

  group('WebFetch', () {
    final fetch = WebFetch(
      graph,
      path: WebPath.parse('/v1.0/me')!,
      account: Account.parse('graph-reader')!,
      keep: BodyToKeep.text,
    );

    test('reads back as written', () {
      final json = jsonDecode(jsonEncode(fetch.toJson()));
      final back = WebFetch.fromJson(_input(json));
      expect(jsonEncode(back.toJson()), jsonEncode(json));
      expect(back.origin, graph);
      expect(back.account, fetch.account);
    });

    test('with no account, absent or null, goes as no one', () {
      final json = {
        'origin': 'https://graph.microsoft.com',
        'path': '/',
        'keep': 'none',
      };
      expect(WebFetch.fromJson(_input(json)).account, isNull);
      expect(
        WebFetch.fromJson(_input({...json, 'account': null})).account,
        isNull,
      );
    });

    test('is refused with a field it does not read, at the input', () {
      final json = {
        ...(jsonDecode(jsonEncode(fetch.toJson()))
            as Map<String, Object?>), // cast-ok: a map just encoded
        'body': 'x',
      };
      expect(
        () => WebFetch.fromJson(_input(json)),
        throwsA(
          isA<JsonFieldException>().having(
            (e) => '${e.path}',
            'path',
            startsWith('input'),
          ),
        ),
      );
    });

    test('is refused without a path or a keep, naming it', () {
      final json = jsonDecode(
        jsonEncode(fetch.toJson()),
      ) as Map<String, Object?>; // cast-ok: a map just encoded
      expect(
        () => WebFetch.fromJson(_input({...json}..remove('path'))),
        throwsA(isA<JsonFieldException>()),
      );
      expect(
        () => WebFetch.fromJson(_input({...json}..remove('keep'))),
        throwsA(isA<JsonFieldException>()),
      );
    });

    test('is refused at its origin when that is not one', () {
      final json = jsonDecode(
        jsonEncode(fetch.toJson()),
      ) as Map<String, Object?>; // cast-ok: a map just encoded
      expect(
        () => WebFetch.fromJson(_input({...json, 'origin': 'nope'})),
        throwsA(
          isA<JsonFieldException>().having(
            (e) => '${e.path}',
            'path',
            'input.origin',
          ),
        ),
      );
    });

    test('asks for the GET it describes', () {
      final request = fetch.asRequest;
      expect(request.method, Method.get);
      expect(request.origin, graph);
      expect(request.path, fetch.path);
      expect(request.account, fetch.account);
      expect(request.keep, BodyToKeep.text);
    });
  });

  group('ChangingRequests', () {
    final post = ProposedRequest.change(
      graph,
      method: ChangingMethod.post,
      path: WebPath.parse('/v1.0/me/messages')!,
      body: TextRequestBody.of('{}', MediaType.parse('application/json')!)!,
      keep: BodyToKeep.none,
    );

    test('are none and never a GET', () {
      expect(ChangingRequests.of([]), isNull);
      expect(
        ChangingRequests.of([
          ProposedRequest.get(graph, keep: BodyToKeep.text),
        ]),
        isNull,
      );
      expect(ChangingRequests.of([post])?.requests, [post]);
    });

    test('read back as written', () {
      final requests = ChangingRequests.of([post, post])!;
      final json = jsonDecode(jsonEncode(requests.toJson()));
      final back = ChangingRequests.fromJson(_input(json));
      expect(back.requests, hasLength(2));
      expect(jsonEncode(back.toJson()), jsonEncode(json));
    });

    test('are refused when empty, at the input', () {
      expect(
        () => ChangingRequests.fromJson(_input(<Object?>[])),
        _refusedAt('input', 'a list of one request or more'),
      );
    });

    test('are refused at a request that is a GET', () {
      final get = encodeProposedRequest(
        ProposedRequest.get(graph, keep: BodyToKeep.text),
      );
      expect(
        () => ChangingRequests.fromJson(
          _input([encodeProposedRequest(post), get]),
        ),
        _refusedAt(
          'input[1]',
          'a request that changes something, since a GET is a fetch',
        ),
      );
    });

    test('are refused at a request claiming a grant', () {
      final granted = {
        ...(encodeProposedRequest(post)!
            as Map<
              String,
              Object?
            >), // cast-ok: encodeProposedRequest writes a map
        'redirects': {'rule': 'none'},
      };
      expect(
        () => ChangingRequests.fromJson(_input([granted])),
        throwsA(
          isA<JsonFieldException>().having(
            (e) => '${e.path}',
            'path',
            startsWith('input[0]'),
          ),
        ),
      );
    });
  });
}
