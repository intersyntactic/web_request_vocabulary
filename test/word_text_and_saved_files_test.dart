import 'dart:convert';

import 'package:checked_json/checked_json.dart';
import 'package:is_web_address_vocabulary/is_web_address_vocabulary.dart';
import 'package:is_web_request_vocabulary/is_web_request_vocabulary.dart';
import 'package:test/test.dart';

/// [json] read through a real JSON text, as it crosses a socket.
JsonValue _overTheWire(Object? json) => JsonValue.decode(jsonEncode(json));

/// The encoded object [json], with [changes] laid over it, read back.
JsonValue _with(Object? json, Map<String, Object?> changes) => JsonValue.parse({
  ...switch (json) {
    final Map<String, Object?> map => map,
    _ => fail('not an object: $json'),
  },
  ...changes,
});

/// [json] as an object, failing the test when it is not one.
Map<String, Object?> _object(Object? json) => switch (json) {
  final Map<String, Object?> map => map,
  _ => fail('not an object: $json'),
};

/// The encoded object [json] without [key], read back.
JsonValue _without(Object? json, String key) => JsonValue.parse(
  {
    ...switch (json) {
      final Map<String, Object?> map => map,
      _ => fail('not an object: $json'),
    },
  }..remove(key),
);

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
final _hash = Sha256.parse('a' * 64)!;
final _otherHash = Sha256.parse('b' * 64)!;
final _reader = DocxModuleVersion.parse('0.3.0')!;
final _ok = switch (ResponseStatus.parse(200)) {
  final SuccessfulStatus s => s,
  _ => throw StateError('200 is successful'),
};

WordTextWindow _window({int maxChars = 4000, Sha256? cutFrom}) =>
    WordTextWindow.of(
      offset: 0,
      maxChars: maxChars,
      readerVersion: _reader,
      cutFrom: cutFrom,
    )!;

final _toFile = ProposedRequest.fetchingToFile(_origin, path: _path);
final _reading = ProposedRequest.readingWordText(
  _origin,
  path: _path,
  window: _window(),
);
final _saves = SavesBodyToFile.upTo(1024 * 1024)!;
final _reads = ReadsWordText.upTo(4000, readerVersion: _reader)!;

void main() {
  group('Sha256', () {
    test('is 64 lowercase hex characters', () {
      expect(Sha256.parse('0123456789abcdef' * 4)?.hex, '0123456789abcdef' * 4);
      expect(Sha256.parse('A' * 64), isNull);
      expect(Sha256.parse('a' * 63), isNull);
      expect(Sha256.parse('a' * 65), isNull);
      expect(Sha256.parse('g' * 64), isNull);
      expect(Sha256.parse(''), isNull);
    });

    test('equal digests are equal', () {
      expect(Sha256.parse('c' * 64), Sha256.parse('c' * 64));
      expect(_hash, isNot(_otherHash));
    });
  });

  group('DocxModuleVersion', () {
    test('is major.minor.patch with no leading zero', () {
      expect(DocxModuleVersion.parse('0.3.0')?.value, '0.3.0');
      expect(DocxModuleVersion.parse('10.20.30')?.value, '10.20.30');
      expect(DocxModuleVersion.parse('0.3'), isNull);
      expect(DocxModuleVersion.parse('01.3.0'), isNull);
      expect(DocxModuleVersion.parse('0.3.0-dev'), isNull);
      expect(DocxModuleVersion.parse(' 0.3.0'), isNull);
    });

    test('a driver can tell whether a grant names its own version', () {
      expect(DocxModuleVersion.parse('0.3.0'), _reader);
      expect(DocxModuleVersion.parse('0.3.1'), isNot(_reader));
    });
  });

  group('limits', () {
    test('a file save is 1 byte to 16 MiB', () {
      expect(SavesBodyToFile.upTo(0), isNull);
      expect(SavesBodyToFile.upTo(1)?.mostBytes, 1);
      expect(
        SavesBodyToFile.upTo(SavesBodyToFile.largestCap)?.mostBytes,
        16 * 1024 * 1024,
      );
      expect(SavesBodyToFile.upTo(SavesBodyToFile.largestCap + 1), isNull);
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

    test('a window starts at 0 or more and keeps 1 character or more', () {
      expect(
        WordTextWindow.of(offset: -1, maxChars: 1, readerVersion: _reader),
        isNull,
      );
      expect(
        WordTextWindow.of(offset: 0, maxChars: 0, readerVersion: _reader),
        isNull,
      );
      expect(ReadsWordText.upTo(0, readerVersion: _reader), isNull);
      expect(
        ReadsWordText.upTo(ReadsWordText.largestCap, readerVersion: _reader),
        isNotNull,
      );
      expect(
        ReadsWordText.upTo(
          ReadsWordText.largestCap + 1,
          readerVersion: _reader,
        ),
        isNull,
      );
      expect(WordTextCut.of(sha256: _hash, totalChars: -1, start: 0), isNull);
      expect(WordTextCut.of(sha256: _hash, totalChars: 0, start: 0), isNotNull);
      expect(WordTextCut.of(sha256: _hash, totalChars: 9, start: -1), isNull);
      expect(WordTextCut.of(sha256: _hash, totalChars: 9, start: 9), isNotNull);
      expect(WordTextCut.of(sha256: _hash, totalChars: 9, start: 10), isNull);
    });
  });

  group('a proposal fails safe for a reader that ignores the new field', () {
    test('a fetch to a file keeps nothing', () {
      expect(_toFile.method, Method.get);
      expect(_toFile.keep, BodyToKeep.none);
      expect(_toFile.keepTo, const FileByHash());
      expect(_toFile.readAs, isNull);
      expect(_toFile.body, isNull);
    });

    test('a Word text read keeps nothing, whatever the site sends', () {
      expect(_reading.method, Method.get);
      expect(_reading.keep, BodyToKeep.none);
      expect(_reading.readAs, isNotNull);
      expect(_reading.keepTo, isNull);
    });
  });

  group('only a dedicated grant grants a new field', () {
    test('under() refuses a fetch to a file, whatever rule it is given', () {
      expect(
        GrantedRequest.under(
          _toFile,
          const FollowsNoRedirect(),
          keeps: const KeepsWholeBody(),
        ),
        isNull,
      );
    });

    test('under() refuses a Word text read', () {
      expect(
        GrantedRequest.under(
          _reading,
          const FollowsNoRedirect(),
          keeps: const KeepsWholeBody(),
        ),
        isNull,
      );
    });

    test('savingToFile grants a fetch to a file and carries the cap', () {
      final granted = GrantedRequest.savingToFile(
        _toFile,
        const FollowsNoRedirect(),
        saves: _saves,
      )!;
      expect(granted.savesToFile, _saves);
      expect(granted.readsWordText, isNull);
      expect(granted.keeps, const KeepsWholeBody());
    });

    test('savingToFile refuses a request that keeps its body', () {
      for (final proposed in [
        ProposedRequest.get(_origin, path: _path),
        ProposedRequest.get(_origin, path: _path, keep: BodyToKeep.text),
        ProposedRequest.get(_origin, path: _path, keep: BodyToKeep.bytes),
        _reading,
      ]) {
        expect(
          GrantedRequest.savingToFile(
            proposed,
            const FollowsNoRedirect(),
            saves: _saves,
          ),
          isNull,
        );
      }
    });

    test('readingWordText grants a window no wider than the rule allows', () {
      final granted = GrantedRequest.readingWordText(
        _reading,
        const FollowsNoRedirect(),
        reads: _reads,
      )!;
      expect(granted.readsWordText, _reads);
      expect(granted.savesToFile, isNull);
      expect(granted.keeps, const KeepsWholeBody());
      expect(
        GrantedRequest.readingWordText(
          ProposedRequest.readingWordText(
            _origin,
            window: _window(maxChars: 4001),
          ),
          const FollowsNoRedirect(),
          reads: _reads,
        ),
        isNull,
      );
    });

    test('readingWordText refuses a window for another reader', () {
      expect(
        GrantedRequest.readingWordText(
          _reading,
          const FollowsNoRedirect(),
          reads: ReadsWordText.upTo(
            4000,
            readerVersion: DocxModuleVersion.parse('0.3.1')!,
          )!,
        ),
        isNull,
      );
    });

    test('readingWordText refuses a request with no window', () {
      for (final proposed in [
        ProposedRequest.get(_origin, keep: BodyToKeep.text),
        _toFile,
      ]) {
        expect(
          GrantedRequest.readingWordText(
            proposed,
            const FollowsNoRedirect(),
            reads: _reads,
          ),
          isNull,
        );
      }
    });

    test('a dedicated grant still confines redirects as under() does', () {
      final elsewhere = AddressPrefix.of(
        Origin.parse('https://other.example.com')!,
        PathPrefix.parse('/')!,
      );
      expect(
        GrantedRequest.savingToFile(
          _toFile,
          RedirectsStayUnder(elsewhere),
          saves: _saves,
        ),
        isNull,
      );
      expect(
        GrantedRequest.readingWordText(
          _reading,
          RedirectsStayUnder(elsewhere),
          reads: _reads,
        ),
        isNull,
      );
    });
  });

  group('on the wire', () {
    test('a request using neither field writes what 0.13.0 wrote', () {
      final json = encodeProposedRequest(
        ProposedRequest.get(_origin, path: _path, keep: BodyToKeep.text),
      );
      expect(_object(json).keys, isNot(contains('keepTo')));
      expect(_object(json).keys, isNot(contains('readAs')));
      final granted = encodeGrantedRequest(
        GrantedRequest.under(
          ProposedRequest.get(_origin, path: _path),
          const FollowsNoRedirect(),
          keeps: const KeepsWholeBody(),
        )!,
      );
      expect(_object(granted).keys, isNot(contains('savesToFile')));
      expect(_object(granted).keys, isNot(contains('readsWordText')));
    });

    test('a fetch to a file round-trips, as a proposal and a grant', () {
      final proposal = decodeProposedRequest(
        _overTheWire(encodeProposedRequest(_toFile)),
      );
      expect(proposal.keepTo, const FileByHash());
      expect(proposal.keep, BodyToKeep.none);
      final granted = decodeGrantedRequest(
        _overTheWire(
          encodeGrantedRequest(
            GrantedRequest.savingToFile(
              _toFile,
              const FollowsNoRedirect(),
              saves: _saves,
            )!,
          ),
        ),
      );
      expect(granted.savesToFile, _saves);
      expect(granted.proposed.keepTo, const FileByHash());
    });

    test('a Word text read round-trips, as a proposal and a grant', () {
      final read = ProposedRequest.readingWordText(
        _origin,
        path: _path,
        window: _window(cutFrom: _hash),
      );
      final proposal = decodeProposedRequest(
        _overTheWire(encodeProposedRequest(read)),
      );
      expect(proposal.readAs?.maxChars, 4000);
      expect(proposal.readAs?.readerVersion, _reader);
      expect(proposal.readAs?.cutFrom, _hash);
      final granted = decodeGrantedRequest(
        _overTheWire(
          encodeGrantedRequest(
            GrantedRequest.readingWordText(
              read,
              const FollowsNoRedirect(),
              reads: _reads,
            )!,
          ),
        ),
      );
      expect(granted.readsWordText, _reads);
    });

    test('keepTo is refused beside a kept body, a non-GET or readAs', () {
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
          _with(json, {'readAs': encodeWordTextWindow(_window())}),
        ),
        _refusing('readAs'),
      );
      expect(
        () => decodeProposedRequest(_with(json, {'keepTo': 'somewhere'})),
        _refusing('keepTo'),
      );
    });

    test('readAs is refused on a request that keeps its body', () {
      final json = encodeProposedRequest(_reading);
      expect(_object(json).keys, isNot(contains('keep')));
      expect(
        () => decodeProposedRequest(_with(json, {'keep': 'text'})),
        _refusing('keep'),
      );
      expect(
        () => decodeProposedRequest(_with(json, {'keep': 'bytes'})),
        _refusing('keep'),
      );
      expect(
        () => decodeProposedRequest(_with(json, {'method': 'post'})),
        _refusing('readAs'),
      );
    });

    test(
      'a window out of range, or with a bad version or hash, is refused',
      () {
        final json = encodeProposedRequest(_reading);
        final window = encodeWordTextWindow(_window());
        for (final bad in <Map<String, Object?>>[
          {'maxChars': 0},
          {'offset': -1},
          {'readerVersion': 'latest'},
          {'cutFrom': 'A' * 64},
        ]) {
          expect(
            () => decodeProposedRequest(
              _with(json, {
                'readAs': {..._object(window), ...bad},
              }),
            ),
            throwsA(isA<JsonFieldException>()),
          );
        }
      },
    );

    test('a request for a file needs a grant that saves to a file', () {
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
            'savesToFile': {'mostBytes': 10},
          }),
        ),
        _refusing('savesToFile'),
      );
    });

    test('a grant to save is refused with any other rule or cap', () {
      final json = encodeGrantedRequest(
        GrantedRequest.savingToFile(
          _toFile,
          const FollowsNoRedirect(),
          saves: _saves,
        )!,
      );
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
              'savesToFile': {'mostBytes': mostBytes},
            }),
          ),
          _refusing('savesToFile.mostBytes'),
        );
      }
      expect(
        () => decodeGrantedRequest(
          _with(json, {
            'readsWordText': {'mostChars': 10},
          }),
        ),
        _refusing('readsWordText'),
      );
    });

    test('a grant to read is refused when its window is wider', () {
      final json = encodeGrantedRequest(
        GrantedRequest.readingWordText(
          _reading,
          const FollowsNoRedirect(),
          reads: _reads,
        )!,
      );
      expect(
        () => decodeGrantedRequest(
          _with(json, {
            'readsWordText': {'mostChars': 3999, 'readerVersion': '0.3.0'},
          }),
        ),
        _refusing('readsWordText'),
      );
      expect(
        () => decodeGrantedRequest(
          _with(json, {
            'readsWordText': {'mostChars': 4000, 'readerVersion': '0.3.1'},
          }),
        ),
        _refusing('readsWordText'),
      );
      expect(
        () => decodeGrantedRequest(_without(json, 'readsWordText')),
        _refusing(''),
      );
    });

    test('a saved file round-trips, and never with a body or created id', () {
      final response = SuccessfulResponse.savedToFile(
        _ok,
        SavedFile.of(
          sha256: _hash,
          sizeInBytes: 1234,
          contentType: ContentType.parse(
            'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
          ),
        )!,
      );
      final json = encodeWebResponse(response);
      final decoded = decodeWebResponse(_overTheWire(json));
      expect(decoded, isA<SuccessfulResponse>());
      final file = (decoded as SuccessfulResponse).savedFile!;
      expect(file.sha256, _hash);
      expect(file.sizeInBytes, 1234);
      expect(file.contentType?.value, contains('wordprocessingml'));
      expect(decoded.body, isA<NoBody>());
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
      final file = _object(_object(json)['savedFile']);
      expect(file.keys, isNot(contains('contentType')));
    });

    test('a window of text round-trips, and without text when it changed', () {
      final cut = WordTextCut.of(sha256: _hash, totalChars: 9000, start: 41)!;
      final withText = decodeWebResponse(
        _overTheWire(
          encodeWebResponse(
            SuccessfulResponse.cutFromWordDocument(
              _ok,
              cut,
              text: const TextBody('Hello'),
            ),
          ),
        ),
      );
      expect((withText as SuccessfulResponse).wordTextCut?.totalChars, 9000);
      expect(withText.wordTextCut?.start, 41);
      expect((withText.body as TextBody).text, 'Hello');
      final changed = decodeWebResponse(
        _overTheWire(
          encodeWebResponse(SuccessfulResponse.cutFromWordDocument(_ok, cut)),
        ),
      );
      expect((changed as SuccessfulResponse).body, isA<NoBody>());
      expect(changed.wordTextCut?.sha256, _hash);
    });

    test('a window too large to record keeps its cut', () {
      final cut = WordTextCut.of(sha256: _hash, totalChars: 9000, start: 0)!;
      final decoded = decodeWebResponse(
        _overTheWire(
          encodeWebResponse(SuccessfulResponse.cutTooLargeToRecord(_ok, cut)),
        ),
      );
      expect((decoded as SuccessfulResponse).body, isA<BodyTooLargeToRecord>());
      expect(decoded.wordTextCut?.totalChars, 9000);
    });

    test('a cut is refused without a start, or with one past the end', () {
      final json = _object(
        encodeWebResponse(
          SuccessfulResponse.cutFromWordDocument(
            _ok,
            WordTextCut.of(sha256: _hash, totalChars: 9, start: 1)!,
          ),
        ),
      );
      final cut = _object(json['wordTextCut']);
      expect(
        () => decodeWebResponse(
          JsonValue.parse({
            ...json,
            'wordTextCut': {...cut}..remove('start'),
          }),
        ),
        throwsA(isA<JsonFieldException>()),
      );
      expect(
        () => decodeWebResponse(
          JsonValue.parse({
            ...json,
            'wordTextCut': {...cut, 'start': 10},
          }),
        ),
        _refusing('wordTextCut.start'),
      );
    });

    test('a window of text is refused with a body that is not text', () {
      final json = encodeWebResponse(
        SuccessfulResponse.cutFromWordDocument(
          _ok,
          WordTextCut.of(sha256: _hash, totalChars: 1, start: 0)!,
        ),
      );
      for (final body in [
        {'kind': 'bytes', 'base64': 'AA=='},
        {'kind': 'none'},
      ]) {
        expect(
          () => decodeWebResponse(_with(json, {'body': body})),
          _refusing('body'),
        );
      }
    });
  });

  group('a rule row holds its consent through the public codec', () {
    test('both consents round-trip', () {
      expect(
        decodeSavesBodyToFile(_overTheWire(encodeSavesBodyToFile(_saves))),
        _saves,
      );
      expect(
        decodeReadsWordText(_overTheWire(encodeReadsWordText(_reads))),
        _reads,
      );
    });

    test('a consent out of range or with an extra field is refused', () {
      expect(
        () => decodeSavesBodyToFile(JsonValue.parse({'mostBytes': 0})),
        _refusing('mostBytes'),
      );
      expect(
        () => decodeReadsWordText(
          JsonValue.parse({'mostChars': 1000001, 'readerVersion': '0.3.0'}),
        ),
        _refusing('mostChars'),
      );
      expect(
        () => decodeReadsWordText(JsonValue.parse({'mostChars': 10})),
        _refusing('readerVersion'),
      );
      expect(
        () => decodeSavesBodyToFile(
          JsonValue.parse({'mostBytes': 10, 'path': '/tmp'}),
        ),
        _unexpectedKey,
      );
    });
  });

  group('WebFetch', () {
    test(
      'readingWordText keeps nothing and its request carries the window',
      () {
        final fetch = WebFetch.readingWordText(
          _origin,
          path: _path,
          window: _window(),
        );
        expect(fetch.keep, BodyToKeep.none);
        expect(fetch.asRequest.readAs?.maxChars, 4000);
        expect(fetch.asRequest.keep, BodyToKeep.none);
        final back = WebFetch.fromJson(_overTheWire(fetch.toJson()));
        expect(back.readAs?.readerVersion, _reader);
        expect(back.asRequest.readAs, isNotNull);
      },
    );

    test('readAs is refused on a fetch that keeps its body', () {
      final json = WebFetch.readingWordText(
        _origin,
        path: _path,
        window: _window(),
      ).toJson();
      expect(
        () => WebFetch.fromJson(_with(json, {'keep': 'text'})),
        _refusing('keep'),
      );
    });

    test('a path template is filled once, and only the path is kept', () {
      final json = {
        ..._object(
          WebFetch.readingWordText(
            _origin,
            path: _path,
            window: _window(),
          ).toJson(),
        ),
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

    test('a fill that is not one plain segment refuses the whole fetch', () {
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
        () => WebFetch.fromJson(
          JsonValue.parse({
            ...base,
            'path': {
              'template': 'no-leading-slash/{name}',
              'fills': {'name': 'x'},
            },
          }),
        ),
        _refusing('path.template'),
      );
      expect(
        () => WebFetch.fromJson(JsonValue.parse({...base, 'path': 3})),
        _refusing('path'),
      );
    });

    test('an ordinary fetch writes no readAs', () {
      final json = WebFetch(_origin, keep: BodyToKeep.text).toJson();
      expect(_object(json).keys, isNot(contains('readAs')));
    });
  });
}
