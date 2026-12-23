import 'dart:convert';

import 'package:checked_json/checked_json.dart';
import 'package:is_web_address_vocabulary/is_web_address_vocabulary.dart';
import 'package:is_web_request_vocabulary/is_web_request_vocabulary.dart';
import 'package:test/test.dart';

/// [json] read through a real JSON text, as it crosses a socket.
JsonValue _overTheWire(Object? json) => JsonValue.decode(jsonEncode(json));

/// [json] as an object, failing the test when it is not one.
Map<String, Object?> _object(Object? json) => switch (json) {
  final Map<String, Object?> map => map,
  _ => fail('not an object: $json'),
};

/// A refusal of the field at [path], whatever it says it wanted.
Matcher _refusing(String path) =>
    throwsA(isA<JsonFieldException>().having((e) => '${e.path}', 'path', path));

final _unexpectedKey = throwsA(
  isA<JsonFieldException>().having(
    (e) => e.message,
    'message',
    contains('is not limited to the fields its decoder reads'),
  ),
);

final _origin = Origin.parse('https://graph.example.com')!;
final _path = WebPath.parse('/v1.0/drives/d/items/f:/Q3.docx:/content')!;
final _writer = DocxModuleVersion.parse('0.3.0')!;
final _otherWriter = DocxModuleVersion.parse('0.4.0')!;
final _hash = Sha256.parse('c' * 64)!;
final _ok = switch (ResponseStatus.parse(201)) {
  final SuccessfulStatus s => s,
  _ => fail('201 is successful'),
};
final _conflict = switch (ResponseStatus.parse(409)) {
  final UnsuccessfulStatus s => s,
  _ => fail('409 is unsuccessful'),
};

final _body = RequestBody.wordDocument(
  '# Q3\n\nDone.',
  writerVersion: _writer,
)!;
final _builds = BuildsWordDocument.by(writerVersion: _writer);

/// The fields share_point's write grant keeps of Graph's answer.
final _keeps = KeepsJsonFields(
  JsonFieldsToKeep.of({
    for (final name in ['name', 'size', 'webUrl'])
      JsonFieldName.parse(name)!: const KeptScalar(),
  })!,
);

ProposedRequest _put({
  ChangingMethod method = ChangingMethod.put,
  RequestBody? body,
  BodyToKeep keep = BodyToKeep.text,
}) => ProposedRequest.change(
  _origin,
  method: method,
  path: _path,
  body: body ?? _body,
  keep: keep,
);

GrantedRequest _granted() => GrantedRequest.puttingWordDocument(
  _put(),
  const FollowsNoRedirect(),
  builds: _builds,
  keeps: _keeps,
)!;

BuiltWordDocument _built({int size = 9120}) => BuiltWordDocument.of(
  sha256: _hash,
  sizeInBytes: size,
  writerVersion: _writer,
)!;

void main() {
  group('RequestBody.wordDocument', () {
    test('fixes the Word content type and names its writer', () {
      expect(_body.text, '# Q3\n\nDone.');
      expect(_body.contentType, ContentType.wordDocument);
      expect(_body.builtAs?.writerVersion, _writer);
      expect(const RequestBody('x', ContentType.json).builtAs, isNull);
    });

    test('holds at most 1 MiB of Markdown, counted in UTF-8 bytes', () {
      final atCap = 'é' * (RequestBody.mostMarkdownBytes ~/ 2);
      expect(
        RequestBody.wordDocument(atCap, writerVersion: _writer),
        isNotNull,
      );
      expect(
        RequestBody.wordDocument('${atCap}a', writerVersion: _writer),
        isNull,
      );
    });
  });

  group('only puttingWordDocument grants a built body', () {
    test('under() refuses a built body, whatever rule or method', () {
      for (final method in ChangingMethod.values) {
        for (final keeps in [const KeepsWholeBody(), _keeps]) {
          expect(
            GrantedRequest.under(
              _put(method: method),
              const FollowsNoRedirect(),
              keeps: keeps,
            ),
            isNull,
            reason: '${method.name} under $keeps',
          );
        }
      }
    });

    test('under() refuses text labelled as a Word document', () {
      for (final type in [
        ContentType.wordDocument.value,
        'Application/VND.openxmlformats-officedocument.wordprocessingml.document',
        '${ContentType.wordDocument.value}; charset=utf-8',
      ]) {
        final body = RequestBody('# Q3', ContentType.parse(type)!);
        expect(body.contentType.namesWordDocument, isTrue, reason: type);
        expect(
          GrantedRequest.under(
            _put(body: body),
            const FollowsNoRedirect(),
            keeps: const KeepsWholeBody(),
          ),
          isNull,
          reason: type,
        );
      }
      expect(ContentType.json.namesWordDocument, isFalse);
      final json = _object(encodeGrantedRequest(_granted()))
        ..remove('buildsWordDocument')
        ..['body'] = {
          'text': '# Q3',
          'contentType': ContentType.wordDocument.value,
        }
        ..['keeps'] = {'rule': 'wholeBody'};
      expect(() => decodeGrantedRequest(JsonValue.parse(json)), _refusing(''));
    });

    test('grants a PUT and carries the consent and the rule', () {
      final granted = _granted();
      expect(granted.buildsWordDocument, _builds);
      expect(granted.keeps, _keeps);
      expect(granted.redirects, const FollowsNoRedirect());
    });

    test('refuses any method but PUT', () {
      for (final method in [
        ChangingMethod.post,
        ChangingMethod.patch,
        ChangingMethod.delete,
      ]) {
        expect(
          GrantedRequest.puttingWordDocument(
            _put(method: method),
            const FollowsNoRedirect(),
            builds: _builds,
            keeps: _keeps,
          ),
          isNull,
          reason: method.name,
        );
      }
    });

    test('refuses a body that is not built by the consented writer', () {
      for (final body in [
        const RequestBody('# Q3', ContentType.wordDocument),
        RequestBody.wordDocument('# Q3', writerVersion: _otherWriter)!,
      ]) {
        expect(
          GrantedRequest.puttingWordDocument(
            _put(body: body),
            const FollowsNoRedirect(),
            builds: _builds,
            keeps: _keeps,
          ),
          isNull,
        );
      }
    });

    test('refuses a redirect rule, links to more pages, or no kept text', () {
      final prefix = AddressPrefix.of(_origin, PathPrefix.parse('/v1.0/')!);
      expect(
        GrantedRequest.puttingWordDocument(
          _put(),
          RedirectsStayUnder(prefix),
          builds: _builds,
          keeps: _keeps,
        ),
        isNull,
      );
      expect(
        GrantedRequest.puttingWordDocument(
          _put(),
          const FollowsNoRedirect(),
          builds: _builds,
          keeps: KeepsJsonFields(_keeps.fields, keepsWhetherMorePages: true),
        ),
        isNull,
      );
      for (final keep in [BodyToKeep.none, BodyToKeep.bytes]) {
        expect(
          GrantedRequest.puttingWordDocument(
            _put(keep: keep),
            const FollowsNoRedirect(),
            builds: _builds,
            keeps: _keeps,
          ),
          isNull,
          reason: keep.name,
        );
      }
    });
  });

  group("Graph's answer to a write", () {
    test('keeps name, size and webUrl, and drops the download link', () {
      final answer = utf8.encode(
        jsonEncode({
          '@odata.context': r'https://graph.microsoft.com/v1.0/$metadata#drives/items/$entity',
          '@microsoft.graph.downloadUrl': 'https://contoso.sharepoint.com/_layouts/15/download.aspx?tempauth=secret',
          'createdDateTime': '2026-12-23T05:00:00Z',
          'eTag': '"{A1B2},1"',
          'id': '01ABCDEF',
          'name': 'Q3.docx',
          'size': 9120,
          'webUrl': 'https://contoso.sharepoint.com/sites/x/Q3.docx',
          'createdBy': {
            'application': {'displayName': 'agent'},
          },
          'file': {
            'mimeType': ContentType.wordDocument.value,
            'hashes': {'quickXorHash': 'abc='},
          },
        }),
      );
      final kept = switch (_granted().keeps) {
        final KeepsJsonFields rule => rule.keepFrom(answer),
        KeepsWholeBody() => fail('a write grant keeps fields'),
      };
      switch (kept) {
        case TextBody(:final text):
          expect(jsonDecode(text), {
            'name': 'Q3.docx',
            'size': 9120,
            'webUrl': 'https://contoso.sharepoint.com/sites/x/Q3.docx',
          });
          expect(text, isNot(contains('tempauth')));
        default:
          fail('kept $kept');
      }
    });

    test('no rule can name the download link', () {
      expect(JsonFieldName.parse('@microsoft.graph.downloadUrl'), isNull);
      final json = _object(encodeGrantedRequest(_granted()));
      expect(
        () => decodeGrantedRequest(
          _overTheWire({
            ...json,
            'keeps': {
              'rule': 'jsonFields',
              'fields': {'name': true, '@microsoft.graph.downloadUrl': true},
            },
          }),
        ),
        throwsA(isA<JsonFieldException>()),
      );
    });
  });

  group('on the wire', () {
    test('a body that is not built writes what 0.13.1 wrote', () {
      expect(encodeRequestBody(const RequestBody('{}', ContentType.json)), {
        'text': '{}',
        'contentType': 'application/json',
      });
    });

    test('a built body round-trips', () {
      final json = encodeRequestBody(_body);
      expect(_object(json)['builtAs'], {
        'kind': 'wordDocumentFromMarkdown',
        'writerVersion': '0.3.0',
      });
      final back = decodeRequestBody(_overTheWire(json));
      expect(back.text, _body.text);
      expect(back.contentType, ContentType.wordDocument);
      expect(back.builtAs, _body.builtAs);
    });

    test('a built body needs the Word type, the cap and a known kind', () {
      final json = _object(encodeRequestBody(_body));
      expect(
        () => decodeRequestBody(
          JsonValue.parse({...json, 'contentType': 'text/markdown'}),
        ),
        _refusing('contentType'),
      );
      expect(
        () => decodeRequestBody(
          JsonValue.parse({
            ...json,
            'text': 'a' * (RequestBody.mostMarkdownBytes + 1),
          }),
        ),
        _refusing('text'),
      );
      expect(
        () => decodeRequestBody(
          JsonValue.parse({
            ...json,
            'builtAs': {'kind': 'pdfFromMarkdown', 'writerVersion': '0.3.0'},
          }),
        ),
        _refusing('builtAs.kind'),
      );
      expect(
        () => decodeRequestBody(
          JsonValue.parse({
            ...json,
            'builtAs': {
              'kind': 'wordDocumentFromMarkdown',
              'writerVersion': '0.3.0',
              'extra': 1,
            },
          }),
        ),
        _unexpectedKey,
      );
    });

    test('a write grant round-trips', () {
      final json = encodeGrantedRequest(_granted());
      expect(_object(json)['buildsWordDocument'], {'writerVersion': '0.3.0'});
      final back = decodeGrantedRequest(_overTheWire(json));
      expect(back.buildsWordDocument, _builds);
      expect(back.keeps, _keeps);
      expect(back.proposed.body?.builtAs, _body.builtAs);
      expect(back.proposed.method, Method.put);
    });

    test('a built body needs a grant that builds', () {
      final json = _object(encodeGrantedRequest(_granted()))
        ..remove('buildsWordDocument');
      expect(() => decodeGrantedRequest(JsonValue.parse(json)), _refusing(''));
    });

    test('a grant that builds refuses at the field that does not fit', () {
      final json = _object(encodeGrantedRequest(_granted()));
      final cases = <String, Map<String, Object?>>{
        'keeps': {
          'keeps': {'rule': 'wholeBody'},
        },
        'redirects': {
          'redirects': encodeRedirectRule(
            RedirectsStayUnder(
              AddressPrefix.of(_origin, PathPrefix.parse('/v1.0/')!),
            ),
          ),
        },
        'savesToFile': {
          'savesToFile': {'mostBytes': 10},
        },
        'buildsWordDocument': {
          'buildsWordDocument': {'writerVersion': '0.4.0'},
        },
        'method': {'method': 'post'},
      };
      for (final MapEntry(key: at, value: change) in cases.entries) {
        expect(
          () => decodeGrantedRequest(JsonValue.parse({...json, ...change})),
          _refusing(at == 'method' ? 'buildsWordDocument' : at),
          reason: at,
        );
      }
      expect(
        () => decodeGrantedRequest(
          JsonValue.parse({
            ...json,
            'keeps': {
              'rule': 'jsonFields',
              'fields': {'name': true},
              'morePages': true,
            },
          }),
        ),
        _refusing('keeps'),
      );
    });

    test('a grant that builds is refused for a body not built', () {
      final json = _object(encodeGrantedRequest(_granted()));
      expect(
        () => decodeGrantedRequest(
          JsonValue.parse({
            ...json,
            'body': {'text': '{}', 'contentType': 'application/json'},
          }),
        ),
        _refusing('buildsWordDocument'),
      );
    });

    test('the consent round-trips through its public codec', () {
      expect(
        decodeBuildsWordDocument(
          _overTheWire(encodeBuildsWordDocument(_builds)),
        ),
        _builds,
      );
      expect(
        () => decodeBuildsWordDocument(
          JsonValue.parse({'writerVersion': '03.0.0'}),
        ),
        _refusing('writerVersion'),
      );
      expect(
        () => decodeBuildsWordDocument(
          JsonValue.parse({'writerVersion': '0.3.0', 'extra': true}),
        ),
        _unexpectedKey,
      );
    });

    test('a built document round-trips on a 2xx and on a refusal', () {
      final kept = SuccessfulResponse(
        _ok,
        body: const TextBody('{"name":"Q3.docx"}'),
        builtDocument: _built(),
      );
      final keptBack = decodeWebResponse(_overTheWire(encodeWebResponse(kept)));
      expect(_object(encodeWebResponse(kept))['builtDocument'], {
        'sha256': 'c' * 64,
        'sizeInBytes': 9120,
        'writerVersion': '0.3.0',
      });
      switch (keptBack) {
        case SuccessfulResponse(:final builtDocument?, body: TextBody()):
          expect(builtDocument.sha256, _hash);
          expect(builtDocument.sizeInBytes, 9120);
          expect(builtDocument.writerVersion, _writer);
        default:
          fail('read back as $keptBack');
      }

      final refused = UnsuccessfulResponse(
        _conflict,
        refusedBecause: 'nameAlreadyExists',
        builtDocument: _built(),
      );
      switch (decodeWebResponse(_overTheWire(encodeWebResponse(refused)))) {
        case UnsuccessfulResponse(:final builtDocument?, :final refusedBecause):
          expect(builtDocument.sha256, _hash);
          expect(refusedBecause, 'nameAlreadyExists');
        case final other:
          fail('read back as $other');
      }
    });

    test('a built document round-trips on a 3xx not followed', () {
      final status = switch (ResponseStatus.parse(307)) {
        final RedirectStatus s => s,
        _ => fail('307 is a redirect'),
      };
      final moved = RedirectNotFollowedResponse(
        status,
        const NoHop(WhyNoHop.noLocation),
        builtDocument: _built(),
      );
      switch (decodeWebResponse(_overTheWire(encodeWebResponse(moved)))) {
        case RedirectNotFollowedResponse(:final builtDocument?):
          expect(builtDocument.sha256, _hash);
          expect(builtDocument.writerVersion, _writer);
        case final other:
          fail('read back as $other');
      }
    });

    test('a response with no built document writes none', () {
      expect(
        _object(encodeWebResponse(SuccessfulResponse(_ok))).keys,
        isNot(contains('builtDocument')),
      );
      expect(
        _object(encodeWebResponse(UnsuccessfulResponse(_conflict))).keys,
        isNot(contains('builtDocument')),
      );
    });

    test('a built document is refused beside a saved file, or negative', () {
      final built = _object(
        encodeWebResponse(SuccessfulResponse(_ok, builtDocument: _built())),
      )['builtDocument'];
      final saved = _object(
        encodeWebResponse(
          SuccessfulResponse.savedToFile(
            _ok,
            SavedFile.of(sha256: _hash, sizeInBytes: 3)!,
          ),
        ),
      );
      expect(
        () => decodeWebResponse(
          JsonValue.parse({...saved, 'builtDocument': built}),
        ),
        _unexpectedKey,
      );
      expect(
        () => decodeWebResponse(
          JsonValue.parse({
            'outcome': 'successful',
            'status': 201,
            'builtDocument': {..._object(built), 'sizeInBytes': -1},
          }),
        ),
        _refusing('builtDocument.sizeInBytes'),
      );
    });
  });

  group('ChangingRequests', () {
    Map<String, Object?> templated(Object? fills) => {
      ..._object(encodeProposedRequest(_put())),
      'path': {
        'template': '/v1.0/drives/d/items/f:/{name}.docx:/content',
        'fills': fills,
      },
    };

    test('a path template is filled once, and only the path is kept', () {
      final requests = ChangingRequests.fromJson(
        _overTheWire([
          templated({'name': 'Q3 report'}),
        ]),
      );
      final path = WebPath.parse(
        '/v1.0/drives/d/items/f:/Q3%20report.docx:/content',
      );
      expect(requests.requests.single.path, path);
      expect(requests.requests.single.body?.builtAs, _body.builtAs);
      switch (requests.toJson()) {
        case [final written]:
          expect(_object(written)['path'], path.toString());
        case final other:
          fail('wrote $other');
      }
    });

    test('a fill that is not one plain segment refuses the request', () {
      for (final name in ['', '..', 'a/b', 'a:b', 'a\ufe30b', 'a%3Ab', 'a?b', 'a#b']) {
        expect(
          () => ChangingRequests.fromJson(
            JsonValue.parse([
              templated({'name': name}),
            ]),
          ),
          throwsA(isA<JsonFieldException>()),
          reason: 'fill ${jsonEncode(name)}',
        );
      }
    });

    test('a logged proposal never holds a template', () {
      expect(
        () => decodeProposedRequest(JsonValue.parse(templated({'name': 'Q3'}))),
        _refusing('path'),
      );
    });
  });
}
