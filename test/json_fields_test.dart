import 'dart:convert';

import 'package:is_web_address_vocabulary/is_web_address_vocabulary.dart';
import 'package:is_web_request_vocabulary/is_web_request_vocabulary.dart';
import 'package:test/test.dart';

JsonFieldName _name(String raw) => JsonFieldName.parse(raw)!;

JsonFieldsToKeep _fields(Map<String, KeptJsonValue> fields) =>
    JsonFieldsToKeep.of({
      for (final MapEntry(:key, :value) in fields.entries) _name(key): value,
    })!;

const _scalar = KeptScalar();

/// A Microsoft Graph listing's fields: each item's name and size, and a
/// folder's child count.
final _listing = KeepsJsonFields(
  _fields({
    'value': _fields({
      'name': _scalar,
      'size': _scalar,
      'folder': _fields({'childCount': _scalar}),
    }),
  }),
);

/// [rule] applied to [json] written as UTF-8 JSON.
ResponseBody _keep(KeepsJsonFields rule, Object? json) =>
    rule.keepFrom(utf8.encode(jsonEncode(json)));

/// The value a [TextBody] holds, read back.
Object? _kept(ResponseBody body) => switch (body) {
  TextBody(:final text) => jsonDecode(text),
  _ => fail('not kept: $body'),
};

JsonPath _at(List<Object> steps) => JsonPath([
  for (final step in steps)
    switch (step) {
      final String name => JsonKey(_name(name)),
      final int index => JsonIndex.of(index)!,
      _ => fail('not a step: $step'),
    },
]);

Matcher _doesNotFitAt(List<Object> steps) =>
    isA<BodyDoesNotFitFields>().having((b) => b.at, 'at', _at(steps));

const _token = 'tempauth=eyJ0eXAiOiJKV1QiLCJh-SECRET';

void main() {
  group('JsonFieldName', () {
    test('is any text without an @', () {
      expect(JsonFieldName.parse('childCount')?.value, 'childCount');
      expect(JsonFieldName.parse('odata.type')?.value, 'odata.type');
    });

    for (final raw in [
      '',
      '@microsoft.graph.downloadUrl',
      '@microsoft.graph.downloadUrlNoAuth',
      '@odata.nextLink',
      'content@odata.mediaReadLink',
      'name@',
    ]) {
      test('refuses "$raw"', () => expect(JsonFieldName.parse(raw), isNull));
    }
  });

  test('JsonFieldsToKeep is never empty', () {
    expect(JsonFieldsToKeep.of({}), isNull);
  });

  group('KeepsJsonFields.keepFrom', () {
    final graphListing = {
      '@odata.context': 'https://graph.example/\$metadata#items',
      'value': [
        {
          '@microsoft.graph.downloadUrl': 'https://dl.example/a?$_token',
          '@microsoft.graph.downloadUrlNoAuth': 'https://dl.example/b?$_token',
          'name': 'Plan.docx',
          'size': 1234,
          'file': {'mimeType': 'application/x'},
          'thumbnails': [
            {'url': 'https://dl.example/t?$_token'},
          ],
        },
        {
          'name': 'Reports',
          'size': 0,
          'folder': {'childCount': 3, 'view': 'x'},
          'webUrl': 'https://tenant.example/Reports',
        },
      ],
    };

    test('keeps only the named fields of a Graph listing', () {
      final body = _keep(_listing, graphListing);
      expect(_kept(body), {
        'value': [
          {'name': 'Plan.docx', 'size': 1234},
          {
            'name': 'Reports',
            'size': 0,
            'folder': {'childCount': 3},
          },
        ],
      });
      expect((body as TextBody).text, isNot(contains('SECRET')));
      expect(body.text, isNot(contains('@')));
    });

    test('a field the rule names but the body lacks stays missing', () {
      expect(
        _kept(
          _keep(_listing, {
            'value': [
              {'name': 'a'},
            ],
          }),
        ),
        {
          'value': [
            {'name': 'a'},
          ],
        },
      );
    });

    test('applies to each object of a list at the top', () {
      final rule = KeepsJsonFields(_fields({'name': _scalar}));
      expect(
        _kept(
          _keep(rule, [
            {'name': 'a', 'secret': _token},
            {'name': 'b'},
          ]),
        ),
        [
          {'name': 'a'},
          {'name': 'b'},
        ],
      );
    });

    test('keeps a null where fields are expected', () {
      expect(
        _kept(
          _keep(_listing, {
            'value': [
              {'name': 'a', 'folder': null},
            ],
          }),
        ),
        {
          'value': [
            {'name': 'a', 'folder': null},
          ],
        },
      );
    });

    test('keeps every kind of scalar as it is', () {
      final rule = KeepsJsonFields(
        _fields({'s': _scalar, 'n': _scalar, 'b': _scalar, 'z': _scalar}),
      );
      expect(_kept(_keep(rule, {'s': 'x', 'n': 1.5, 'b': false, 'z': null})), {
        's': 'x',
        'n': 1.5,
        'b': false,
        'z': null,
      });
    });

    test('keeps the last value of a key the body repeats', () {
      final rule = KeepsJsonFields(_fields({'name': _scalar}));
      expect(
        _kept(rule.keepFrom(utf8.encode('{"name": "first", "name": "last"}'))),
        {'name': 'last'},
      );
    });

    group('does not fit', () {
      test('an object where a scalar is named', () {
        expect(
          _keep(_listing, {
            'value': [
              {'name': 'a'},
              {
                'name': {'url': _token},
              },
            ],
          }),
          _doesNotFitAt(['value', 1, 'name']),
        );
      });

      test('a list where a scalar is named', () {
        expect(
          _keep(_listing, {
            'value': [
              {
                'size': [1, 2],
              },
            ],
          }),
          _doesNotFitAt(['value', 0, 'size']),
        );
      });

      test('a scalar where fields are named', () {
        expect(_keep(_listing, {'value': _token}), _doesNotFitAt(['value']));
      });

      test('a list item that is not an object', () {
        expect(
          _keep(_listing, {
            'value': [
              {'name': 'a'},
              _token,
            ],
          }),
          _doesNotFitAt(['value', 1]),
        );
      });

      test('a scalar at the top', () {
        expect(_keep(_listing, _token), _doesNotFitAt([]));
        expect(_keep(_listing, null), _doesNotFitAt([]));
      });

      test('a list at the top holding a list', () {
        expect(
          _keep(_listing, [
            [
              {'value': <Object?>[]},
            ],
          ]),
          _doesNotFitAt([0]),
        );
      });

      test('is placed by the rule\'s names only, never the body\'s', () {
        final body = _keep(_listing, {
          'value': [
            {'name': 'a'},
            {'name': 'b', _token: 1},
            {'name': <Object?>[]},
          ],
        });
        expect(body, _doesNotFitAt(['value', 2, 'name']));
        expect(jsonEncode(encodeResponseBody(body)), isNot(contains('SECRET')));
      });

      // Written as bytes: jsonEncode can't write infinity, which is the
      // point.
      for (final number in ['1e400', '-1e400']) {
        test('a number too large to write back, $number', () {
          final bytes = utf8.encode('{"value": [{"size": $number}]}');
          expect(_listing.keepFrom(bytes), _doesNotFitAt(['value', 0, 'size']));
        });
      }
    });

    test('keeps a large but finite number', () {
      final rule = KeepsJsonFields(_fields({'n': _scalar}));
      expect(_kept(rule.keepFrom(utf8.encode('{"n": 1e300}'))), {'n': 1e300});
    });

    group('is not JSON', () {
      final rule = KeepsJsonFields(_fields({'name': _scalar}));
      final cases = {
        'invalid UTF-8': [0x7b, 0xff, 0x7d],
        'a byte order mark': [0xef, 0xbb, 0xbf, ...utf8.encode('{}')],
        'something after the value': utf8.encode('{"name": "a"} {}'),
        'plain text': utf8.encode('name: a'),
        'nothing': <int>[],
      };
      for (final MapEntry(key: what, value: bytes) in cases.entries) {
        test(what, () => expect(rule.keepFrom(bytes), isA<BodyNotJson>()));
      }
    });
  });

  group('GrantedRequest.under', () {
    final origin = Origin.parse('https://graph.example')!;

    for (final keep in [BodyToKeep.none, BodyToKeep.bytes]) {
      test('refuses JSON fields for a request keeping ${keep.name}', () {
        expect(
          GrantedRequest.under(
            ProposedRequest.get(origin, keep: keep),
            const FollowsNoRedirect(),
            keeps: _listing,
          ),
          isNull,
        );
      });
    }

    test('grants JSON fields to a request keeping text', () {
      expect(
        GrantedRequest.under(
          ProposedRequest.get(origin, keep: BodyToKeep.text),
          const FollowsNoRedirect(),
          keeps: _listing,
        )?.keeps,
        same(_listing),
      );
    });
  });

  group('wire', () {
    final origin = Origin.parse('https://graph.example')!;
    final granted = GrantedRequest.under(
      ProposedRequest.get(origin, keep: BodyToKeep.text),
      const FollowsNoRedirect(),
      keeps: _listing,
    )!;

    test('writes the fields sorted, true for a scalar', () {
      expect(
        jsonEncode(encodeResponseBodyRule(_listing)),
        ('{"rule":"jsonFields","fields":{"value":{"folder":{"childCount":true},'
            '"name":true,"size":true}}}'),
      );
    });

    test('a granted request carries its rule across', () {
      final read = decodeGrantedRequest(
        jsonDecode(jsonEncode(encodeGrantedRequest(granted))),
      );
      expect(
        encodeResponseBodyRule(read.keeps),
        encodeResponseBodyRule(_listing),
      );
    });

    Map<String, Object?> grantedWith(Object? keeps) => {
      ...switch (encodeGrantedRequest(granted)) {
        final Map<String, Object?> map => map,
        _ => fail('not an object'),
      },
      'keeps': keeps,
    };

    Matcher refusing(String message) => throwsA(
      isA<FormatException>().having((e) => e.message, 'message', message),
    );

    test('a granted request without keeps is refused', () {
      final json = grantedWith(null)..remove('keeps');
      expect(
        () => decodeGrantedRequest(json),
        refusing('request.keeps: missing'),
      );
    });

    test('JSON fields for a request not keeping text are refused', () {
      final json = {
        ...grantedWith(encodeResponseBodyRule(_listing)),
        'keep': 'bytes',
      };
      expect(
        () => decodeGrantedRequest(json),
        refusing('request.keeps: cannot be granted to this request'),
      );
    });

    final refusals = {
      'a name with an @': (
        {
          'rule': 'jsonFields',
          'fields': {
            'value': {'@microsoft.graph.downloadUrl': true},
          },
        },
        'request.keeps.fields: names a field that is empty or holds "@"',
      ),
      'an empty name': (
        {
          'rule': 'jsonFields',
          'fields': {'': true},
        },
        'request.keeps.fields: names a field that is empty or holds "@"',
      ),
      'no fields': (
        {'rule': 'jsonFields', 'fields': <String, Object?>{}},
        'request.keeps.fields: empty',
      ),
      'nested fields that are empty': (
        {
          'rule': 'jsonFields',
          'fields': {'value': <String, Object?>{}},
        },
        'request.keeps.fields: empty',
      ),
      'false for a field': (
        {
          'rule': 'jsonFields',
          'fields': {'name': false},
        },
        'request.keeps.fields: holds a value not true or an object',
      ),
      'fields missing': (
        {'rule': 'jsonFields'},
        'request.keeps.fields: not an object',
      ),
      'a whole body with fields': (
        {
          'rule': 'wholeBody',
          'fields': {'name': true},
        },
        'request.keeps: carries a field its rule does not',
      ),
      'an unknown rule': (
        {'rule': 'someFields'},
        'request.keeps.rule: not "wholeBody" or "jsonFields"',
      ),
    };
    for (final MapEntry(key: what, value: (keeps, message))
        in refusals.entries) {
      test('refuses $what', () {
        expect(
          () => decodeGrantedRequest(grantedWith(keeps)),
          refusing(message),
        );
      });
    }

    for (final body in <ResponseBody>[
      const BodyNotJson(),
      BodyDoesNotFitFields(_at(['value', 3, 'folder'])),
      BodyDoesNotFitFields(JsonPath.top),
    ]) {
      test('carries ${body.runtimeType} across', () {
        final json = jsonDecode(jsonEncode(encodeResponseBody(body)));
        final read = decodeResponseBody(json);
        expect(encodeResponseBody(read), encodeResponseBody(body));
        expect(read.runtimeType, body.runtimeType);
      });
    }

    test('writes where a body did not fit as keys and positions', () {
      expect(
        encodeResponseBody(BodyDoesNotFitFields(_at(['value', 3, 'folder']))),
        {
          'kind': 'doesNotFitFields',
          'at': ['value', 3, 'folder'],
        },
      );
    });

    for (final key in ['@microsoft.graph.downloadUrl', 'url@odata.x', '']) {
      test('refuses "$key" as a key in a path', () {
        expect(
          () => decodeResponseBody({
            'kind': 'doesNotFitFields',
            'at': ['value', key],
          }),
          refusing('body.at[1]: a key that is empty or holds "@"'),
        );
      });
    }

    test('refuses a negative position', () {
      expect(
        () => decodeResponseBody({
          'kind': 'doesNotFitFields',
          'at': ['value', -1],
        }),
        refusing('body.at[1]: negative'),
      );
    });

    test('refuses notJson carrying a field', () {
      expect(
        () => decodeResponseBody({'kind': 'notJson', 'at': <Object?>[]}),
        refusing('body: carries a field its kind does not'),
      );
    });
  });

  test('a path reads as keys and positions from the top', () {
    expect('${_at(['value', 3, 'folder'])}', r'$.value[3].folder');
    expect('${JsonPath.top}', r'$');
  });
}
