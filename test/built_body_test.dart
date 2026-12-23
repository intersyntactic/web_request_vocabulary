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
final _builder = ProgramRelease.parse(
  name: 'is_docx_module.markdown_to_docx',
  version: '0.4.0',
)!;
final _otherBuilder = ProgramRelease.parse(
  name: 'is_docx_module.markdown_to_docx',
  version: '0.4.1',
)!;
final _sends = ContentType.parse(
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
)!;
final _hash = Sha256.parse('c' * 64)!;
final _ok = switch (ResponseStatus.parse(201)) {
  final SuccessfulStatus s => s,
  _ => fail('201 is successful'),
};
final _conflict = switch (ResponseStatus.parse(409)) {
  final UnsuccessfulStatus s => s,
  _ => fail('409 is unsuccessful'),
};

final _body = RequestBody.builtFrom(
  '# Q3\n\nDone.',
  builder: _builder,
  contentType: _sends,
)!;
final _builds = BuildsBody.of(
  builder: _builder,
  sends: _sends,
  method: ChangingMethod.put,
  mostSourceBytes: 64 * 1024,
)!;

/// The fields a row keeps of Graph's answer to a write.
final _keeps = KeepsJsonFields(
  JsonFieldsToKeep.of({
    for (final name in ['name', 'size', 'webUrl'])
      JsonFieldName.parse(name)!: const KeptScalar(),
  })!,
);

ProposedRequest _send({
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

GrantedRequest _granted() => GrantedRequest.sendingBuiltBody(
  _send(),
  const FollowsNoRedirect(),
  builds: _builds,
  keeps: _keeps,
)!;

BuiltBody _built({int size = 9120}) =>
    BuiltBody.of(sha256: _hash, sizeInBytes: size, builder: _builder)!;

void main() {
  group('ProgramRelease', () {
    test('is a dotted lowercase name and major.minor.patch', () {
      expect(_builder.toString(), 'is_docx_module.markdown_to_docx@0.4.0');
      for (final (name, version) in [
        ('', '0.4.0'),
        ('Docx', '0.4.0'),
        ('1docx', '0.4.0'),
        ('a..b', '0.4.0'),
        ('a/b', '0.4.0'),
        ('docx', '04.0.0'),
        ('docx', '0.4'),
        ('docx', '0.4.0-beta'),
      ]) {
        expect(
          ProgramRelease.parse(name: name, version: version),
          isNull,
          reason: '$name@$version',
        );
      }
    });

    test('two releases of one builder are different builders', () {
      expect(_builder == _otherBuilder, isFalse);
    });
  });

  group('RequestBody.builtFrom', () {
    test('names its builder and the type the rule will check', () {
      expect(_body.text, '# Q3\n\nDone.');
      expect(_body.contentType, _sends);
      expect(_body.builtBy, _builder);
      expect(const RequestBody('x', ContentType.json).builtBy, isNull);
    });

    test('holds at most 1 MiB of source, counted in UTF-8 bytes', () {
      final atCap = 'é' * (BuildsBody.largestSource ~/ 2);
      expect(
        RequestBody.builtFrom(atCap, builder: _builder, contentType: _sends),
        isNotNull,
      );
      expect(
        RequestBody.builtFrom(
          '${atCap}a',
          builder: _builder,
          contentType: _sends,
        ),
        isNull,
      );
    });
  });

  group('BuildsBody', () {
    test('a rule allows 1 byte to 1 MiB of source', () {
      for (final (most, allowed) in [
        (0, false),
        (1, true),
        (BuildsBody.largestSource, true),
        (BuildsBody.largestSource + 1, false),
      ]) {
        expect(
          BuildsBody.of(
                builder: _builder,
                sends: _sends,
                method: ChangingMethod.put,
                mostSourceBytes: most,
              ) !=
              null,
          allowed,
          reason: '$most',
        );
      }
    });
  });

  group('only sendingBuiltBody grants a built body', () {
    test('under() refuses a built body, whatever rule or method', () {
      for (final method in ChangingMethod.values) {
        for (final keeps in [const KeepsWholeBody(), _keeps]) {
          expect(
            GrantedRequest.under(
              _send(method: method),
              const FollowsNoRedirect(),
              keeps: keeps,
            ),
            isNull,
            reason: '${method.name} under $keeps',
          );
        }
      }
    });

    test('grants what the rule consents to, and carries its choices', () {
      final granted = _granted();
      expect(granted.buildsBody, _builds);
      expect(granted.keeps, _keeps);
      expect(granted.redirects, const FollowsNoRedirect());
    });

    test('the row chooses how much of the answer to keep', () {
      expect(
        GrantedRequest.sendingBuiltBody(
          _send(),
          const FollowsNoRedirect(),
          builds: _builds,
          keeps: const KeepsWholeBody(),
        )?.keeps,
        const KeepsWholeBody(),
      );
      expect(
        GrantedRequest.sendingBuiltBody(
          _send(keep: BodyToKeep.none),
          const FollowsNoRedirect(),
          builds: _builds,
          keeps: _keeps,
        ),
        isNull,
        reason: 'a fields rule pairs only with kept text',
      );
    });

    test('refuses any method but the one the rule names', () {
      for (final method in [
        ChangingMethod.post,
        ChangingMethod.patch,
        ChangingMethod.delete,
      ]) {
        expect(
          GrantedRequest.sendingBuiltBody(
            _send(method: method),
            const FollowsNoRedirect(),
            builds: _builds,
            keeps: _keeps,
          ),
          isNull,
          reason: method.name,
        );
      }
    });

    test('refuses another builder, another type, or a body not built', () {
      for (final body in [
        RequestBody('# Q3', _sends),
        RequestBody.builtFrom(
          '# Q3',
          builder: _otherBuilder,
          contentType: _sends,
        )!,
        RequestBody.builtFrom(
          '# Q3',
          builder: _builder,
          contentType: ContentType.textPlain,
        )!,
      ]) {
        expect(
          GrantedRequest.sendingBuiltBody(
            _send(body: body),
            const FollowsNoRedirect(),
            builds: _builds,
            keeps: _keeps,
          ),
          isNull,
        );
      }
    });

    test('refuses source over the rule\'s cap', () {
      final small = BuildsBody.of(
        builder: _builder,
        sends: _sends,
        method: ChangingMethod.put,
        mostSourceBytes: 4,
      )!;
      expect(
        GrantedRequest.sendingBuiltBody(
          _send(),
          const FollowsNoRedirect(),
          builds: small,
          keeps: _keeps,
        ),
        isNull,
      );
    });

    test('refuses any redirect rule, since a hop would resend the bytes', () {
      final prefix = AddressPrefix.of(_origin, PathPrefix.parse('/v1.0/')!);
      expect(
        GrantedRequest.sendingBuiltBody(
          _send(),
          RedirectsStayUnder(prefix),
          builds: _builds,
          keeps: _keeps,
        ),
        isNull,
      );
    });
  });

  group("Graph's answer to a write", () {
    test('a fields rule keeps name, size and webUrl, not the download', () {
      final answer = utf8.encode(
        jsonEncode({
          '@odata.context': r'https://graph.microsoft.com/v1.0/$metadata#drives/items/$entity',
          '@microsoft.graph.downloadUrl': 'https://contoso.sharepoint.com/_layouts/15/download.aspx?tempauth=secret',
          'id': '01ABCDEF',
          'name': 'Q3.docx',
          'size': 9120,
          'webUrl': 'https://contoso.sharepoint.com/sites/x/Q3.docx',
          'file': {
            'hashes': {'quickXorHash': 'abc='},
          },
        }),
      );
      switch (_keeps.keepFrom(answer)) {
        case TextBody(:final text):
          expect(jsonDecode(text), {
            'name': 'Q3.docx',
            'size': 9120,
            'webUrl': 'https://contoso.sharepoint.com/sites/x/Q3.docx',
          });
          expect(text, isNot(contains('tempauth')));
        case final other:
          fail('kept $other');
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
      expect(_object(json)['builtBy'], {
        'name': 'is_docx_module.markdown_to_docx',
        'version': '0.4.0',
      });
      final back = decodeRequestBody(_overTheWire(json));
      expect(back.text, _body.text);
      expect(back.contentType, _sends);
      expect(back.builtBy, _builder);
    });

    test('a built body needs a valid builder and the cap', () {
      final json = _object(encodeRequestBody(_body));
      expect(
        () => decodeRequestBody(
          JsonValue.parse({
            ...json,
            'text': 'a' * (BuildsBody.largestSource + 1),
          }),
        ),
        _refusing('text'),
      );
      expect(
        () => decodeRequestBody(
          JsonValue.parse({
            ...json,
            'builtBy': {'name': 'Docx', 'version': '0.4.0'},
          }),
        ),
        _refusing('builtBy'),
      );
      expect(
        () => decodeRequestBody(
          JsonValue.parse({
            ...json,
            'builtBy': {'name': 'docx', 'version': '0.4.0', 'extra': 1},
          }),
        ),
        _unexpectedKey,
      );
    });

    test('a grant that sends a built body round-trips', () {
      final json = encodeGrantedRequest(_granted());
      expect(_object(json)['buildsBody'], {
        'builder': {
          'name': 'is_docx_module.markdown_to_docx',
          'version': '0.4.0',
        },
        'sends': _sends.value,
        'method': 'put',
        'mostSourceBytes': 65536,
      });
      final back = decodeGrantedRequest(_overTheWire(json));
      expect(back.buildsBody, _builds);
      expect(back.keeps, _keeps);
      expect(back.proposed.body?.builtBy, _builder);
      expect(back.proposed.method, Method.put);
    });

    test('a built body needs a grant that sends one', () {
      final json = _object(encodeGrantedRequest(_granted()))
        ..remove('buildsBody');
      expect(() => decodeGrantedRequest(JsonValue.parse(json)), _refusing(''));
    });

    test(
      'a grant that sends a built body refuses at the field that does not fit',
      () {
        final json = _object(encodeGrantedRequest(_granted()));
        final builds = _object(json['buildsBody']);
        final cases = <String, Map<String, Object?>>{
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
          'keeps': {'keep': 'none'},
          'buildsBody': {
            'buildsBody': {...builds, 'method': 'post'},
          },
          'buildsBody.method': {
            'buildsBody': {...builds, 'method': 'get'},
          },
          'buildsBody.mostSourceBytes': {
            'buildsBody': {...builds, 'mostSourceBytes': 0},
          },
        };
        for (final MapEntry(key: at, value: change) in cases.entries) {
          expect(
            () => decodeGrantedRequest(JsonValue.parse({...json, ...change})),
            _refusing(at),
            reason: at,
          );
        }
      },
    );

    test('a grant that sends a built body is refused for a body not built', () {
      final json = _object(encodeGrantedRequest(_granted()));
      expect(
        () => decodeGrantedRequest(
          JsonValue.parse({
            ...json,
            'body': {'text': '{}', 'contentType': 'application/json'},
          }),
        ),
        _refusing('buildsBody'),
      );
    });

    test('the consent round-trips through its public codec', () {
      expect(
        decodeBuildsBody(_overTheWire(encodeBuildsBody(_builds))),
        _builds,
      );
      expect(
        () => decodeBuildsBody(
          JsonValue.parse({..._object(encodeBuildsBody(_builds)), 'extra': 1}),
        ),
        _unexpectedKey,
      );
    });

    test('a built body is recorded on a 2xx, a 3xx and a refusal', () {
      final redirect = switch (ResponseStatus.parse(307)) {
        final RedirectStatus s => s,
        _ => fail('307 is a redirect'),
      };
      final responses = <WebResponse>[
        SuccessfulResponse(
          _ok,
          body: const TextBody('{"name":"Q3.docx"}'),
          builtBody: _built(),
        ),
        RedirectNotFollowedResponse(
          redirect,
          const NoHop(WhyNoHop.noLocation),
          builtBody: _built(),
        ),
        UnsuccessfulResponse(
          _conflict,
          refusedBecause: 'nameAlreadyExists',
          builtBody: _built(),
        ),
      ];
      for (final response in responses) {
        final json = encodeWebResponse(response);
        expect(_object(json)['builtBody'], {
          'sha256': 'c' * 64,
          'sizeInBytes': 9120,
          'builder': {
            'name': 'is_docx_module.markdown_to_docx',
            'version': '0.4.0',
          },
        });
        final built = switch (decodeWebResponse(_overTheWire(json))) {
          SuccessfulResponse(:final builtBody) ||
          RedirectNotFollowedResponse(:final builtBody) ||
          UnsuccessfulResponse(:final builtBody) => builtBody,
        };
        expect(built?.sha256, _hash);
        expect(built?.builder, _builder);
      }
    });

    test('a response with no built body writes none', () {
      expect(
        _object(encodeWebResponse(SuccessfulResponse(_ok))).keys,
        isNot(contains('builtBody')),
      );
      expect(
        _object(encodeWebResponse(UnsuccessfulResponse(_conflict))).keys,
        isNot(contains('builtBody')),
      );
    });

    test('a built body is refused beside a saved file, or negative', () {
      final built = _object(
        encodeWebResponse(SuccessfulResponse(_ok, builtBody: _built())),
      )['builtBody'];
      final saved = _object(
        encodeWebResponse(
          SuccessfulResponse.savedToFile(
            _ok,
            SavedFile.of(sha256: _hash, sizeInBytes: 3)!,
          ),
        ),
      );
      expect(
        () =>
            decodeWebResponse(JsonValue.parse({...saved, 'builtBody': built})),
        _unexpectedKey,
      );
      expect(
        () => decodeWebResponse(
          JsonValue.parse({
            'outcome': 'successful',
            'status': 201,
            'builtBody': {..._object(built), 'sizeInBytes': -1},
          }),
        ),
        _refusing('builtBody.sizeInBytes'),
      );
    });
  });

  group('ChangingRequests', () {
    Map<String, Object?> templated(Object? fills) => {
      ..._object(encodeProposedRequest(_send())),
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
      expect(requests.requests.single.body?.builtBy, _builder);
      switch (requests.toJson()) {
        case [final written]:
          expect(_object(written)['path'], path.toString());
        case final other:
          fail('wrote $other');
      }
    });

    test('a fill that is not one plain segment refuses the request', () {
      for (final name in [
        '',
        '..',
        'a/b',
        'a:b',
        'a\ufe30b',
        'a%3Ab',
        'a?b',
        'a#b',
      ]) {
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
