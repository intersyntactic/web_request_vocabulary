import 'dart:convert';

import 'package:checked_json/checked_json.dart';
import 'package:is_content_id/is_content_id.dart';
import 'package:is_media_type/is_media_type.dart';
import 'package:is_trajectory_os_user_vocabulary/is_trajectory_os_user_vocabulary.dart';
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

/// The encoded object [json], with [changes] laid over it, read back.
JsonValue _with(Object? json, Map<String, Object?> changes) =>
    JsonValue.parse({..._object(json), ...changes});

/// The encoded object [json] without [key], read back.
JsonValue _without(Object? json, String key) =>
    JsonValue.parse({..._object(json)}..remove(key));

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
final _path = WebPath.parse('/v1.0/drives/d/items/i/content')!;
final _hash = ObjectId.parse('a' * 64)!;
final _otherHash = ObjectId.parse('b' * 64)!;
final _ok = switch (ResponseStatus.parse(200)) {
  final SuccessfulStatus s => s,
  _ => fail('200 is successful'),
};
final _docx = MediaType.parse(
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
)!;

final _toFile = ProposedRequest.fetchingToFile(_origin, path: _path);
final _suit = NumberedSuit.parse('ens-suit-2')!;
final _saves = SavesBodyToFile.upTo(1024 * 1024)!;
final _sends = SendsBuiltFile.upTo(1024 * 1024, method: ChangingMethod.put)!;

/// A PUT of the built file named by [_hash], unless [body] is given.
ProposedRequest _put({
  ChangingMethod method = ChangingMethod.put,
  RequestBody? body,
  BodyToKeep keep = BodyToKeep.text,
}) => ProposedRequest.change(
  _origin,
  method: method,
  path: _path,
  body: body ?? BuiltFile(_hash, _docx),
  keep: keep,
);

/// The fields a row keeps of Graph's answer to a write.
final _keeps = KeepsJsonFields(
  JsonFieldsToKeep.of({
    for (final name in ['name', 'size', 'webUrl'])
      JsonFieldName.parse(name)!: const KeptScalar(),
  })!,
);

GrantedRequest _sending() => GrantedRequest.sendingBuiltFile(
  _put(),
  const FollowsNoRedirect(),
  sends: _sends,
  suit: _suit,
  keeps: _keeps,
)!;

GrantedRequest _saving() => GrantedRequest.savingToFile(
  _toFile,
  const FollowsNoRedirect(),
  saves: _saves,
  suit: _suit,
)!;

void main() {
  group('ObjectId', () {
    test('is 64 lowercase hex characters', () {
      expect(
        ObjectId.parse('0123456789abcdef' * 4)?.hex,
        '0123456789abcdef' * 4,
      );
      for (final bad in ['A' * 64, 'a' * 63, 'a' * 65, 'g' * 64, '']) {
        expect(ObjectId.parse(bad), isNull, reason: bad);
      }
    });

    test('equal digests are equal', () {
      expect(ObjectId.parse('c' * 64), ObjectId.parse('c' * 64));
      expect(_hash, isNot(_otherHash));
    });
  });

  group('limits', () {
    test('a file save and a file send are 1 byte to 16 MiB', () {
      expect(SavesBodyToFile.upTo(0), isNull);
      expect(SavesBodyToFile.upTo(1)?.mostBytes, 1);
      expect(SavesBodyToFile.upTo(SavesBodyToFile.largestCap + 1), isNull);
      int? sendCap(int most) =>
          SendsBuiltFile.upTo(most, method: ChangingMethod.put)?.mostBytes;
      expect(sendCap(0), isNull);
      expect(sendCap(1), 1);
      expect(sendCap(SendsBuiltFile.largestCap), 16 * 1024 * 1024);
      expect(sendCap(SendsBuiltFile.largestCap + 1), isNull);
    });

    test('a saved file is 0 bytes to 16 MiB', () {
      expect(SavedFile.of(sha256: _hash, sizeInBytes: -1), isNull);
      expect(SavedFile.of(sha256: _hash, sizeInBytes: 0), isNotNull);
      expect(
        SavedFile.of(
          sha256: _hash,
          sizeInBytes: SavesBodyToFile.largestCap + 1,
        ),
        isNull,
      );
    });
  });

  group('TextRequestBody', () {
    test('refuses text JSON cannot carry', () {
      expect(TextRequestBody.of('{"a":1}', MediaType.json)?.text, '{"a":1}');
      for (final bad in ['a\ud800b', 'a\udc00', 'a\ufffeb', 'a\u{1fffe}']) {
        expect(
          TextRequestBody.of(bad, MediaType.textPlain),
          isNull,
          reason: jsonEncode(bad),
        );
      }
    });
  });

  group('saving a fetched body to a file', () {
    test('a fetch to a file keeps nothing', () {
      expect(_toFile.method, Method.get);
      expect(_toFile.keep, BodyToKeep.none);
      expect(_toFile.keepTo, const FileByHash());
      expect(_toFile.body, isNull);
    });

    test('under() refuses it, whatever rule it is given', () {
      for (final keeps in [const KeepsWholeBody(), _keeps]) {
        expect(
          GrantedRequest.under(
            _toFile,
            const FollowsNoRedirect(),
            keeps: keeps,
          ),
          isNull,
        );
      }
    });

    test('savingToFile grants it and carries the cap', () {
      final granted = _saving();
      expect(granted.savesToFile?.consent, _saves);
      expect(granted.savesToFile?.suit, _suit);
      expect(granted.sendsBuiltFile, isNull);
      expect(granted.keeps, const KeepsWholeBody());
    });

    test('savingToFile refuses a request that is not a fetch to a file', () {
      for (final proposed in [
        ProposedRequest.get(_origin, path: _path),
        ProposedRequest.get(_origin, path: _path, keep: BodyToKeep.text),
        _put(),
      ]) {
        expect(
          GrantedRequest.savingToFile(
            proposed,
            const FollowsNoRedirect(),
            saves: _saves,
            suit: _suit,
          ),
          isNull,
        );
      }
    });

    test('savingToFile still confines redirects as under() does', () {
      final elsewhere = AddressPrefix.of(
        Origin.parse('https://other.example.com')!,
        PathPrefix.parse('/')!,
      );
      expect(
        GrantedRequest.savingToFile(
          _toFile,
          RedirectsStayUnder(elsewhere),
          saves: _saves,
          suit: _suit,
        ),
        isNull,
      );
    });
  });

  group('sending a built file', () {
    test('under() refuses it, whatever rule or method', () {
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

    test('sendingBuiltFile grants it and carries the cap and the rule', () {
      final granted = _sending();
      expect(granted.sendsBuiltFile?.consent, _sends);
      expect(granted.sendsBuiltFile?.suit, _suit);
      expect(granted.savesToFile, isNull);
      expect(granted.keeps, _keeps);
      expect(granted.proposed.body, BuiltFile(_hash, _docx));
    });

    test('the row chooses how much of the answer to keep', () {
      expect(
        GrantedRequest.sendingBuiltFile(
          _put(),
          const FollowsNoRedirect(),
          sends: _sends,
          suit: _suit,
          keeps: const KeepsWholeBody(),
        )?.keeps,
        const KeepsWholeBody(),
      );
      expect(
        GrantedRequest.sendingBuiltFile(
          _put(keep: BodyToKeep.none),
          const FollowsNoRedirect(),
          sends: _sends,
          suit: _suit,
          keeps: _keeps,
        ),
        isNull,
        reason: 'a fields rule pairs only with kept text',
      );
    });

    test('sendingBuiltFile refuses a text body or no body', () {
      for (final proposed in [
        _put(body: TextRequestBody.of('# Q3', _docx)),
        ProposedRequest.changeWithNoBody(_origin, method: ChangingMethod.put),
        _toFile,
      ]) {
        expect(
          GrantedRequest.sendingBuiltFile(
            proposed,
            const FollowsNoRedirect(),
            sends: _sends,
            suit: _suit,
            keeps: _keeps,
          ),
          isNull,
        );
      }
    });

    test('sendingBuiltFile grants only the method consented to', () {
      for (final consented in ChangingMethod.values) {
        for (final method in ChangingMethod.values) {
          final granted = GrantedRequest.sendingBuiltFile(
            _put(method: method),
            const FollowsNoRedirect(),
            sends: SendsBuiltFile.upTo(10, method: consented)!,
            suit: _suit,
            keeps: _keeps,
          );
          expect(
            granted?.proposed.method,
            method == consented ? method.method : null,
            reason: '${method.name} under consent to ${consented.name}',
          );
        }
      }
    });

    test('consents to different methods differ', () {
      expect(
        SendsBuiltFile.upTo(10, method: ChangingMethod.post),
        isNot(SendsBuiltFile.upTo(10, method: ChangingMethod.put)),
      );
    });

    test('sendingBuiltFile refuses any redirect rule', () {
      final prefix = AddressPrefix.of(_origin, PathPrefix.parse('/v1.0/')!);
      expect(
        GrantedRequest.sendingBuiltFile(
          _put(),
          RedirectsStayUnder(prefix),
          sends: _sends,
          suit: _suit,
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
          '@microsoft.graph.downloadUrl': 'https://contoso.sharepoint.com/_layouts/15/download.aspx?tempauth=secret',
          'id': '01ABCDEF',
          'name': 'Q3.docx',
          'size': 9120,
          'webUrl': 'https://contoso.sharepoint.com/sites/x/Q3.docx',
        }),
      );
      switch (_keeps.keepFrom(answer)) {
        case TextBody(:final text):
          expect(jsonDecode(text), {
            'name': 'Q3.docx',
            'size': 9120,
            'webUrl': 'https://contoso.sharepoint.com/sites/x/Q3.docx',
          });
        case final other:
          fail('kept $other');
      }
    });

    test('no rule can name the download link', () {
      expect(JsonFieldName.parse('@microsoft.graph.downloadUrl'), isNull);
    });
  });

  group('on the wire', () {
    test('a request using neither consent writes neither', () {
      final granted = encodeGrantedRequest(
        GrantedRequest.under(
          ProposedRequest.get(_origin, path: _path),
          const FollowsNoRedirect(),
          keeps: const KeepsWholeBody(),
        )!,
      );
      expect(_object(granted).keys, isNot(contains('savesToFile')));
      expect(_object(granted).keys, isNot(contains('sendsBuiltFile')));
      expect(_object(granted).keys, isNot(contains('keepTo')));
    });

    test('a text body writes text and its type', () {
      expect(encodeRequestBody(TextRequestBody.of('{}', MediaType.json)!), {
        'text': '{}',
        'contentType': 'application/json',
      });
    });

    test('a built file body writes its hash and type, and round-trips', () {
      final json = encodeRequestBody(BuiltFile(_hash, _docx));
      expect(json, {'builtFile': 'a' * 64, 'contentType': _docx.value});
      expect(decodeRequestBody(_overTheWire(json)), BuiltFile(_hash, _docx));
    });

    test('a body is text or a built file, never both or neither', () {
      final built = encodeRequestBody(BuiltFile(_hash, _docx));
      expect(
        () => decodeRequestBody(_with(built, {'text': 'x'})),
        _unexpectedKey,
      );
      expect(
        () => decodeRequestBody(_without(built, 'builtFile')),
        _refusing('text'),
      );
      expect(
        () => decodeRequestBody(_with(built, {'builtFile': 'A' * 64})),
        _refusing('builtFile'),
      );
    });

    test('a fetch to a file round-trips, as a proposal and a grant', () {
      final proposal = decodeProposedRequest(
        _overTheWire(encodeProposedRequest(_toFile)),
      );
      expect(proposal.keepTo, const FileByHash());
      expect(proposal.keep, BodyToKeep.none);
      final granted = decodeGrantedRequest(
        _overTheWire(encodeGrantedRequest(_saving())),
      );
      expect(granted.savesToFile?.consent, _saves);
      expect(granted.savesToFile?.suit, _suit);
      expect(granted.proposed.keepTo, const FileByHash());
    });

    test('a built file send round-trips as a grant', () {
      final json = encodeGrantedRequest(_sending());
      expect(_object(json)['sendsBuiltFile'], {
        'mostBytes': 1024 * 1024,
        'method': 'put',
        'suit': 'ens-suit-2',
      });
      final granted = decodeGrantedRequest(_overTheWire(json));
      expect(granted.sendsBuiltFile?.consent, _sends);
      expect(granted.sendsBuiltFile?.suit, _suit);
      expect(granted.keeps, _keeps);
      expect(granted.proposed.body, BuiltFile(_hash, _docx));
    });

    test('keepTo is refused beside a kept body, a non-GET or a body', () {
      final json = encodeProposedRequest(_toFile);
      expect(
        () => decodeProposedRequest(_with(json, {'keep': 'text'})),
        _refusing('keep'),
      );
      expect(
        () => decodeProposedRequest(_with(json, {'method': 'post'})),
        _refusing('keepTo'),
      );
      expect(
        () => decodeProposedRequest(
          _with(json, {
            'body': {'text': 'x', 'contentType': 'text/plain'},
          }),
        ),
        _refusing('body'),
      );
      expect(
        () => decodeProposedRequest(_with(json, {'keepTo': 'somewhere'})),
        _refusing('keepTo'),
      );
    });

    test('each kind of request needs its own consent, and no other', () {
      final ordinary = encodeGrantedRequest(
        GrantedRequest.under(
          ProposedRequest.get(_origin, path: _path),
          const FollowsNoRedirect(),
          keeps: const KeepsWholeBody(),
        )!,
      );
      expect(
        () => decodeGrantedRequest(_with(ordinary, {'keepTo': 'fileByHash'})),
        _refusing(''),
      );
      expect(
        () => decodeGrantedRequest(
          _with(ordinary, {
            'savesToFile': {'mostBytes': 10, 'suit': 'ens-suit-2'},
          }),
        ),
        _refusing('savesToFile'),
      );
      expect(
        () => decodeGrantedRequest(
          _without(encodeGrantedRequest(_sending()), 'sendsBuiltFile'),
        ),
        _refusing(''),
      );
      final text = encodeGrantedRequest(
        GrantedRequest.under(
          _put(body: TextRequestBody.of('{}', MediaType.json)),
          const FollowsNoRedirect(),
          keeps: _keeps,
        )!,
      );
      expect(
        () => decodeGrantedRequest(
          _with(text, {
            'sendsBuiltFile': {
              'mostBytes': 10,
              'method': 'put',
              'suit': 'ens-suit-2',
            },
          }),
        ),
        _refusing('sendsBuiltFile'),
      );
    });

    test('a file grant needs a suit, and a real one', () {
      for (final json in [
        encodeGrantedRequest(_saving()),
        encodeGrantedRequest(_sending()),
      ]) {
        final key = _object(json).containsKey('savesToFile')
            ? 'savesToFile'
            : 'sendsBuiltFile';
        final consent = _object(_object(json)[key]);
        expect(
          () => decodeGrantedRequest(
            _with(json, {
              key: {...consent}..remove('suit'),
            }),
          ),
          throwsA(isA<JsonFieldException>()),
          reason: '$key with no suit',
        );
        for (final bad in ['root', 'ens-loop-2', 'nobody', '', 'ens-suit-0']) {
          expect(
            () => decodeGrantedRequest(
              _with(json, {
                key: {...consent, 'suit': bad},
              }),
            ),
            _refusing('$key.suit'),
            reason: '$key suit "$bad"',
          );
        }
      }
    });

    test('a grant to save is refused with any other rule or cap', () {
      final json = encodeGrantedRequest(_saving());
      expect(
        () => decodeGrantedRequest(
          _with(json, {
            'keeps': {
              'rule': 'jsonFields',
              'fields': {'id': true},
            },
          }),
        ),
        _refusing('keeps'),
      );
      for (final mostBytes in [0, SavesBodyToFile.largestCap + 1]) {
        expect(
          () => decodeGrantedRequest(
            _with(json, {
              'savesToFile': {'mostBytes': mostBytes, 'suit': 'ens-suit-2'},
            }),
          ),
          _refusing('savesToFile.mostBytes'),
        );
      }
      expect(
        () => decodeGrantedRequest(
          _with(json, {
            'sendsBuiltFile': {
              'mostBytes': 10,
              'method': 'put',
              'suit': 'ens-suit-2',
            },
          }),
        ),
        _refusing('sendsBuiltFile'),
      );
    });

    test('a grant to send is refused with a redirect rule, an unpaired rule '
        'or a cap out of range', () {
      final json = encodeGrantedRequest(_sending());
      expect(
        () => decodeGrantedRequest(
          _with(json, {
            'redirects': encodeRedirectRule(
              RedirectsStayUnder(
                AddressPrefix.of(_origin, PathPrefix.parse('/v1.0/')!),
              ),
            ),
          }),
        ),
        _refusing('redirects'),
      );
      expect(
        () => decodeGrantedRequest(_with(json, {'keep': 'none'})),
        _refusing('keeps'),
      );
      for (final mostBytes in [0, SendsBuiltFile.largestCap + 1]) {
        expect(
          () => decodeGrantedRequest(
            _with(json, {
              'sendsBuiltFile': {
                'mostBytes': mostBytes,
                'method': 'put',
                'suit': 'ens-suit-2',
              },
            }),
          ),
          _refusing('sendsBuiltFile.mostBytes'),
        );
      }
    });

    test('a grant to send is refused unless its consent names the method '
        'of its request', () {
      final json = encodeGrantedRequest(_sending());
      for (final method in ['post', 'patch', 'delete']) {
        expect(
          () => decodeGrantedRequest(_with(json, {'method': method})),
          _refusing('sendsBuiltFile'),
          reason: 'a $method request under consent to put',
        );
      }
      for (final method in ['get', 'PUT', '', null]) {
        expect(
          () => decodeGrantedRequest(
            _with(json, {
              'sendsBuiltFile': {
                'mostBytes': 10,
                'method': method,
                'suit': 'ens-suit-2',
              },
            }),
          ),
          _refusing('sendsBuiltFile.method'),
          reason: 'consent to $method',
        );
      }
      expect(
        () => decodeGrantedRequest(
          _with(json, {
            'sendsBuiltFile': {'mostBytes': 10, 'suit': 'ens-suit-2'},
          }),
        ),
        _refusing('sendsBuiltFile.method'),
        reason: 'no method',
      );
    });

    test('a saved file round-trips, and never with a body or created id', () {
      final response = SuccessfulResponse.savedToFile(
        _ok,
        SavedFile.of(sha256: _hash, sizeInBytes: 1234, contentType: _docx)!,
      );
      final json = encodeWebResponse(response);
      switch (decodeWebResponse(_overTheWire(json))) {
        case SuccessfulResponse(:final savedFile?, :final body):
          expect(savedFile.sha256, _hash);
          expect(savedFile.sizeInBytes, 1234);
          expect(savedFile.contentType, _docx);
          expect(body, isA<NoBody>());
        case final other:
          fail('read back as $other');
      }
      expect(
        () => decodeWebResponse(
          _with(json, {
            'body': {'kind': 'text', 'text': 'x'},
          }),
        ),
        _unexpectedKey,
      );
      expect(
        () => decodeWebResponse(_with(json, {'created': 'x'})),
        _unexpectedKey,
      );
    });

    test('a saved file with no content type writes none', () {
      final json = encodeWebResponse(
        SuccessfulResponse.savedToFile(
          _ok,
          SavedFile.of(sha256: _hash, sizeInBytes: 1)!,
        ),
      );
      expect(
        _object(_object(json)['savedFile']).keys,
        isNot(contains('contentType')),
      );
    });
  });

  group('a rule row holds its consent through the public codec', () {
    test('both consents round-trip', () {
      expect(
        decodeSavesBodyToFile(_overTheWire(encodeSavesBodyToFile(_saves))),
        _saves,
      );
      expect(
        decodeSendsBuiltFile(_overTheWire(encodeSendsBuiltFile(_sends))),
        _sends,
      );
    });

    test('a consent out of range or with an extra field is refused', () {
      expect(
        () => decodeSavesBodyToFile(JsonValue.parse({'mostBytes': 0})),
        _refusing('mostBytes'),
      );
      expect(
        () => decodeSendsBuiltFile(
          JsonValue.parse({
            'mostBytes': SendsBuiltFile.largestCap + 1,
            'method': 'put',
          }),
        ),
        _refusing('mostBytes'),
      );
      expect(
        () => decodeSendsBuiltFile(
          JsonValue.parse({'mostBytes': 10, 'method': 'put', 'path': '/tmp'}),
        ),
        _unexpectedKey,
      );
    });

    test('consent to send round-trips every method, and no GET', () {
      for (final method in ChangingMethod.values) {
        final sends = SendsBuiltFile.upTo(10, method: method)!;
        expect(encodeSendsBuiltFile(sends), {
          'mostBytes': 10,
          'method': method.name,
        });
        expect(
          decodeSendsBuiltFile(_overTheWire(encodeSendsBuiltFile(sends))),
          sends,
        );
      }
      for (final bad in [
        {'mostBytes': 10},
        {'mostBytes': 10, 'method': 'get'},
        {'mostBytes': 10, 'method': 'secret'},
      ]) {
        expect(
          () => decodeSendsBuiltFile(JsonValue.parse(bad)),
          _refusing('method'),
          reason: '$bad',
        );
      }
    });
  });

  group('WebFetch.toFile', () {
    test('asks to save the body, and keeps nothing', () {
      final fetch = WebFetch.toFile(_origin, path: _path);
      expect(fetch.keep, BodyToKeep.none);
      expect(fetch.keepTo, const FileByHash());
      final request = fetch.asRequest;
      expect(request.keepTo, const FileByHash());
      expect(request.method, Method.get);
      expect(
        GrantedRequest.savingToFile(
          request,
          const FollowsNoRedirect(),
          saves: _saves,
          suit: _suit,
        ),
        isNotNull,
      );
      expect(WebFetch(_origin, keep: BodyToKeep.text).keepTo, isNull);
    });

    test('round-trips, and an ordinary fetch writes no keepTo', () {
      final json = WebFetch.toFile(_origin, path: _path).toJson();
      expect(_object(json)['keepTo'], 'fileByHash');
      final back = WebFetch.fromJson(_overTheWire(json));
      expect(back.keepTo, const FileByHash());
      expect(back.path, _path);
      expect(
        _object(WebFetch(_origin, keep: BodyToKeep.text).toJson()).keys,
        isNot(contains('keepTo')),
      );
    });

    test('keepTo is refused beside a kept body, or as anything else', () {
      final json = WebFetch.toFile(_origin, path: _path).toJson();
      expect(
        () => WebFetch.fromJson(_with(json, {'keep': 'text'})),
        _refusing('keep'),
      );
      expect(
        () => WebFetch.fromJson(_with(json, {'keepTo': 'somewhere'})),
        _refusing('keepTo'),
      );
    });

    test('a template path fills as for any fetch', () {
      final fetch = WebFetch.fromJson(
        _overTheWire({
          ..._object(WebFetch.toFile(_origin).toJson()),
          'path': {
            'template': '/v1.0/drives/d/items/f:/{name}.docx:/content',
            'fills': {'name': 'Q3 report'},
          },
        }),
      );
      expect(
        fetch.asRequest.path,
        WebPath.parse('/v1.0/drives/d/items/f:/Q3%20report.docx:/content'),
      );
      expect(fetch.asRequest.keepTo, const FileByHash());
    });
  });

  group('path templates', () {
    test('a fetch fills its template once, and keeps only the path', () {
      final json = {
        ..._object(WebFetch(_origin, keep: BodyToKeep.none).toJson()),
        'path': {
          'template': '/v1.0/drives/d/items/f:/{name}.docx:/content',
          'fills': {'name': 'Q3 report'},
        },
      };
      final fetch = WebFetch.fromJson(_overTheWire(json));
      expect(
        fetch.path,
        WebPath.parse('/v1.0/drives/d/items/f:/Q3%20report.docx:/content'),
      );
      expect(_object(fetch.toJson())['path'], fetch.path.toString());
      expect(fetch.asRequest.path, fetch.path);
    });

    test('a send fills its template once, and keeps only the path', () {
      final requests = ChangingRequests.fromJson(
        _overTheWire([
          {
            ..._object(encodeProposedRequest(_put())),
            'path': {
              'template': '/v1.0/drives/d/items/f:/{name}.docx:/content',
              'fills': {'name': 'Q3 report'},
            },
          },
        ]),
      );
      final path = WebPath.parse(
        '/v1.0/drives/d/items/f:/Q3%20report.docx:/content',
      );
      expect(requests.requests.single.path, path);
      expect(requests.requests.single.body, BuiltFile(_hash, _docx));
      switch (requests.toJson()) {
        case [final written]:
          expect(_object(written)['path'], path.toString());
        case final other:
          fail('wrote $other');
      }
    });

    test('a fill that is not one plain segment refuses the request', () {
      final base = _object(WebFetch(_origin, keep: BodyToKeep.none).toJson());
      for (final name in [
        '',
        '.',
        '..',
        'a/b',
        r'a\b',
        'a:b',
        'a\u0001b',
        'a\u0085b',
        'a\ud800b',
        'a\ufe30b',
        'a%3Ab',
        'a?b',
        'a#b',
      ]) {
        expect(
          () => WebFetch.fromJson(
            JsonValue.parse({
              ...base,
              'path': {
                'template': '/files/{name}.docx',
                'fills': {'name': name},
              },
            }),
          ),
          throwsA(isA<JsonFieldException>()),
          reason: 'fill ${jsonEncode(name)}',
        );
      }
    });

    test('fills must name exactly the template holes', () {
      final base = _object(WebFetch(_origin, keep: BodyToKeep.none).toJson());
      for (final fills in <Map<String, Object?>>[
        {},
        {'other': 'x'},
        {'name': 'x', 'other': 'y'},
      ]) {
        expect(
          () => WebFetch.fromJson(
            JsonValue.parse({
              ...base,
              'path': {'template': '/files/{name}', 'fills': fills},
            }),
          ),
          _refusing('path.fills'),
        );
      }
      expect(
        () => WebFetch.fromJson(JsonValue.parse({...base, 'path': 3})),
        _refusing('path'),
      );
    });

    test('a logged proposal never holds a template', () {
      expect(
        () => decodeProposedRequest(
          JsonValue.parse({
            ..._object(encodeProposedRequest(_put())),
            'path': {
              'template': '/files/{name}',
              'fills': {'name': 'Q3'},
            },
          }),
        ),
        _refusing('path'),
      );
    });
  });
}
