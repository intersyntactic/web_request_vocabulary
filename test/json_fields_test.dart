import 'dart:convert';

import 'package:checked_json/checked_json.dart';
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

    group('keeps text checked_json reads back', () {
      final rule = KeepsJsonFields(_fields({'s': _scalar, 'n': _scalar}));

      /// [body] kept by [rule], read back through checked_json.
      JsonValue readBack(String body) =>
          switch (rule.keepFrom(utf8.encode(body))) {
            TextBody(:final text) => JsonValue.decode(text),
            final other => fail('not kept: $other'),
          };

      for (final (what, written) in [
        ('a lone surrogate written as an escape', r'"x\udead"'),
        ('U+FFFE written as an escape', r'"x\ufffe"'),
        ('U+FFFE written in the body', '"x\uFFFE"'),
      ]) {
        test('replacing $what with U+FFFD', () {
          final kept = readBack('{"s": $written}');
          expect(kept.asObject().string('s'), 'x\uFFFD');
        });
      }

      test('keeps a whole surrogate pair as it is', () {
        expect(
          readBack(r'{"s": "\ud83d\ude00"}').asObject().string('s'),
          '\u{1F600}',
        );
      });

      for (final number in [
        '9007199254740992',
        '-9007199254740993',
        '9007199254740993.0',
        '1e20',
      ]) {
        test('a whole number checked_json refuses, $number, does not fit', () {
          final bytes = utf8.encode('{"n": $number}');
          expect(rule.keepFrom(bytes), _doesNotFitAt(['n']));
        });
      }

      for (final number in ['9007199254740991', '-9007199254740991', '1e21']) {
        test('a number checked_json reads, $number, is kept', () {
          expect(readBack('{"n": $number}').asObject().has('n'), isTrue);
        });
      }
    });

    group('is past checked_json\'s limits, so is not read', () {
      final rule = KeepsJsonFields(_fields({'a': _scalar}));

      String objectOf(int keys) =>
          '{${[for (var i = 0; i < keys; i++) '"k$i": 0'].join(',')}}';

      test('an object of ${jsonObjectKeyCountLimit + 1} keys', () {
        expect(
          rule.keepFrom(utf8.encode(objectOf(jsonObjectKeyCountLimit + 1))),
          isA<BodyNotJson>(),
        );
      });

      test('an object of $jsonObjectKeyCountLimit keys is still kept', () {
        expect(
          _kept(rule.keepFrom(utf8.encode(objectOf(jsonObjectKeyCountLimit)))),
          <String, Object?>{},
        );
      });

      test('a list of objects, each at the limit, is still kept', () {
        final list = [
          for (var i = 0; i < 4; i++) objectOf(jsonObjectKeyCountLimit),
        ];
        expect(_kept(rule.keepFrom(utf8.encode('[${list.join(',')}]'))), [
          for (var i = 0; i < 4; i++) <String, Object?>{},
        ]);
      });

      test('nesting deeper than checked_json reads', () {
        final depth = jsonObjectNestingLimit + 1;
        final text = '${'[' * depth}${']' * depth}';
        expect(rule.keepFrom(utf8.encode(text)), isA<BodyNotJson>());
      });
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

  group('KeepsJsonFields.keepFrom keeping whether there are more pages', () {
    final paging = KeepsJsonFields(
      _fields({
        'value': _fields({'name': _scalar}),
      }),
      keepsWhetherMorePages: true,
    );
    const link =
        'https://graph.example/v1.0/drives/b!x/items/root/children?'
        '\$skiptoken=$_token';

    test('says true when the body links a next page, never the link', () {
      expect(link, contains(_token), reason: 'the link must carry the token');
      final body = paging.keepFrom(
        utf8.encode(
          jsonEncode({
            'value': [
              {'name': 'a.docx', 'id': 'secret-id'},
            ],
            '@odata.nextLink': link,
            '@odata.context': link,
          }),
        ),
      );
      expect(_kept(body), {
        'value': [
          {'name': 'a.docx'},
        ],
        KeepsJsonFields.morePagesName: true,
      });
      final text = (body as TextBody).text;
      expect(text, isNot(contains('skiptoken')));
      expect(text, isNot(contains(_token)));
      expect(text, isNot(contains('graph.example')));
    });

    test('says false when the body has no next link', () {
      expect(
        _kept(
          _keep(paging, {
            'value': [
              {'name': 'a.docx'},
            ],
          }),
        ),
        {
          'value': [
            {'name': 'a.docx'},
          ],
          KeepsJsonFields.morePagesName: false,
        },
      );
    });

    test('says false even when no named field is there', () {
      expect(_kept(_keep(paging, <String, Object?>{})), {
        KeepsJsonFields.morePagesName: false,
      });
    });

    for (final (what, value) in [
      ('null', null),
      ('empty', ''),
      ('a number', 1),
      ('true', true),
      ('an object', {'href': _token}),
      ('a list', [_token]),
    ]) {
      test('a next link that is $what does not fit, at the top', () {
        expect(
          _keep(paging, {'value': <Object?>[], '@odata.nextLink': value}),
          _doesNotFitAt([]),
        );
      });
    }

    test('a list at the top does not fit, since it cannot say', () {
      expect(
        _keep(paging, [
          {'name': 'a.docx'},
        ]),
        _doesNotFitAt([]),
      );
    });

    test('a named field that does not fit is placed as without paging', () {
      expect(
        _keep(paging, {
          'value': [
            {'name': <Object?>[]},
          ],
          '@odata.nextLink': link,
        }),
        _doesNotFitAt(['value', 0, 'name']),
      );
    });

    test('a body that @morePages takes past a limit is kept as none of it', () {
      final wide = KeepsJsonFields(
        _fields({
          for (var i = 0; i < jsonObjectKeyCountLimit; i++)
            'k$i': const KeptScalar(),
        }),
        keepsWhetherMorePages: true,
      );
      Map<String, Object?> keys(int count) => {
        for (var i = 0; i < count; i++) 'k$i': i,
      };
      expect(_keep(wide, keys(jsonObjectKeyCountLimit)), isA<BodyNotJson>());
      final fits = _keep(wide, keys(jsonObjectKeyCountLimit - 1));
      expect(
        JsonValue.decode((fits as TextBody).text), // cast-ok: test
        isA<JsonObject>(),
      );

      final listed = KeepsJsonFields(
        _fields({
          'v': _fields({'i': const KeptScalar()}),
        }),
        keepsWhetherMorePages: true,
      );
      // Each item is two values, its object and its number; the list and
      // the object holding it are two more.
      String items(int count) =>
          '{"v":[${List.filled(count, '{"i":1}').join(',')}]}';
      final most = (jsonValueCountLimit - 2) ~/ 2;
      expect(listed.keepFrom(utf8.encode(items(most))), isA<BodyNotJson>());
      final body = listed.keepFrom(utf8.encode(items(most - 1)));
      expect(
        JsonValue.decode((body as TextBody).text), // cast-ok: test
        isA<JsonObject>(),
      );
    });

    test('a body naming @morePages itself cannot set it', () {
      expect(
        _kept(
          _keep(paging, {
            'value': <Object?>[],
            KeepsJsonFields.morePagesName: true,
          }),
        ),
        {'value': <Object?>[], KeepsJsonFields.morePagesName: false},
      );
    });

    test('without paging nothing is written, list tops still fit', () {
      final plain = KeepsJsonFields(paging.fields);
      expect(
        _kept(_keep(plain, {'value': <Object?>[], '@odata.nextLink': link})),
        {'value': <Object?>[]},
      );
      expect(_kept(_keep(plain, [<String, Object?>{}])), [<String, Object?>{}]);
    });
  });

  group('equality', () {
    KeepsJsonFields rule(
      Map<String, KeptJsonValue> fields, {
      bool more = false,
    }) => KeepsJsonFields(_fields(fields), keepsWhetherMorePages: more);

    // Built without const, so no two are identical.
    test('a scalar equals a scalar', () {
      expect(identical(KeptScalar(), KeptScalar()), isFalse);
      expect(KeptScalar(), KeptScalar());
      expect(KeptScalar().hashCode, KeptScalar().hashCode);
    });

    test('a whole body equals a whole body', () {
      expect(identical(KeepsWholeBody(), KeepsWholeBody()), isFalse);
      expect(KeepsWholeBody(), KeepsWholeBody());
      expect(KeepsWholeBody().hashCode, KeepsWholeBody().hashCode);
      expect(KeepsWholeBody(), isNot(_listing));
    });

    test('fields built in another order are equal, nested too', () {
      final a = rule({
        'value': _fields({'name': _scalar, 'size': _scalar}),
        'id': _scalar,
      });
      final b = rule({
        'id': KeptScalar(),
        'value': _fields({'size': KeptScalar(), 'name': _scalar}),
      });
      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });

    for (final (what, other) in [
      (
        'a field fewer',
        rule({
          'value': _fields({'name': _scalar}),
        }),
      ),
      (
        'a field more',
        rule({
          'value': _fields({'name': _scalar, 'size': _scalar}),
          'id': _scalar,
          'etag': _scalar,
        }),
      ),
      (
        'a scalar where fields are kept',
        rule({'value': _scalar, 'id': _scalar}),
      ),
      (
        'a nested name changed',
        rule({
          'value': _fields({'name': _scalar, 'eTag': _scalar}),
          'id': _scalar,
        }),
      ),
      (
        'paging on',
        rule({
          'value': _fields({'name': _scalar, 'size': _scalar}),
          'id': _scalar,
        }, more: true),
      ),
    ]) {
      test('differs with $what', () {
        final base = rule({
          'value': _fields({'name': _scalar, 'size': _scalar}),
          'id': _scalar,
        });
        expect(base, isNot(other));
        expect(other, isNot(base));
      });
    }

    test('a rule read back from the wire equals the one written', () {
      for (final written in [
        _listing,
        KeepsJsonFields(_listing.fields, keepsWhetherMorePages: true),
        const KeepsWholeBody(),
      ]) {
        final read = decodeResponseBodyRule(
          JsonValue.parse(
            jsonDecode(jsonEncode(encodeResponseBodyRule(written))),
          ),
        );
        expect(read, written);
        expect(read.hashCode, written.hashCode);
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
        JsonValue.parse(jsonDecode(jsonEncode(encodeGrantedRequest(granted)))),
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
        () => decodeGrantedRequest(JsonValue.parse(json)),
        refusing('`keeps` is not present'),
      );
    });

    test('JSON fields for a request not keeping text are refused', () {
      final json = {
        ...grantedWith(encodeResponseBodyRule(_listing)),
        'keep': 'bytes',
      };
      expect(
        () => decodeGrantedRequest(JsonValue.parse(json)),
        refusing('`keeps` is not a rule this request can be granted under'),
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
        '`keeps.fields{0}{0}` is not a field name that is not empty and '
            'holds no "@"',
      ),
      'an empty name': (
        {
          'rule': 'jsonFields',
          'fields': {'': true},
        },
        '`keeps.fields{0}` is not a field name that is not empty and holds '
            'no "@"',
      ),
      'no fields': (
        {'rule': 'jsonFields', 'fields': <String, Object?>{}},
        '`keeps.fields` is not an object of one field or more',
      ),
      'nested fields that are empty': (
        {
          'rule': 'jsonFields',
          'fields': {'value': <String, Object?>{}},
        },
        '`keeps.fields{0}` is not an object of one field or more',
      ),
      'false for a field': (
        {
          'rule': 'jsonFields',
          'fields': {'name': false},
        },
        '`keeps.fields{0}` is not true or an object of fields',
      ),
      'fields missing': (
        {'rule': 'jsonFields'},
        '`keeps.fields` is not present',
      ),
      'a whole body with fields': (
        {
          'rule': 'wholeBody',
          'fields': {'name': true},
        },
        '`keeps` is not limited to the fields its decoder reads (1 more)',
      ),
      'an unknown rule': (
        {'rule': 'someFields'},
        '`keeps.rule` is not one of `wholeBody`, `jsonFields`',
      ),
      'morePages written false': (
        {
          'rule': 'jsonFields',
          'fields': {'name': true},
          'morePages': false,
        },
        '`keeps.morePages` is not true, or absent',
      ),
      'morePages written null': (
        {
          'rule': 'jsonFields',
          'fields': {'name': true},
          'morePages': null,
        },
        '`keeps.morePages` is not true, or absent',
      ),
      'morePages on a whole body': (
        {'rule': 'wholeBody', 'morePages': true},
        '`keeps` is not limited to the fields its decoder reads (1 more)',
      ),
    };
    for (final MapEntry(key: what, value: (keeps, message))
        in refusals.entries) {
      test('refuses $what', () {
        expect(
          () => decodeGrantedRequest(JsonValue.parse(grantedWith(keeps))),
          refusing(message),
        );
      });
    }

    for (final body in <ResponseBody>[
      const BodyNotJson(),
      BodyDoesNotFitFields(_at(['value', 3, 'folder'])),
      BodyDoesNotFitFields(JsonPath.top),
      const BodyTooLargeToRecord(),
    ]) {
      test('carries ${body.runtimeType} across', () {
        final json = jsonDecode(jsonEncode(encodeResponseBody(body)));
        final read = decodeResponseBody(JsonValue.parse(json));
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
          () => decodeResponseBody(
            JsonValue.parse({
              'kind': 'doesNotFitFields',
              'at': ['value', key],
            }),
          ),
          refusing('`at[1]` is not a key that is not empty and holds no "@"'),
        );
      });
    }

    test('refuses a negative position', () {
      expect(
        () => decodeResponseBody(
          JsonValue.parse({
            'kind': 'doesNotFitFields',
            'at': ['value', -1],
          }),
        ),
        refusing('`at[1]` is not a position, 0 or more'),
      );
    });

    test('refuses notJson carrying a field', () {
      expect(
        () => decodeResponseBody(
          JsonValue.parse({'kind': 'notJson', 'at': <Object?>[]}),
        ),
        refusing(
          'the value is not limited to the fields its decoder reads (1 more)',
        ),
      );
    });

    test('writes a body too large to record as its kind alone', () {
      expect(encodeResponseBody(const BodyTooLargeToRecord()), {
        'kind': 'tooLargeToRecord',
      });
    });

    test('refuses tooLargeToRecord carrying a field', () {
      expect(
        () => decodeResponseBody(
          JsonValue.parse({'kind': 'tooLargeToRecord', 'text': 'a'}),
        ),
        refusing(
          'the value is not limited to the fields its decoder reads (1 more)',
        ),
      );
    });

    test('writes morePages only when kept, and carries it across', () {
      final paging = KeepsJsonFields(
        _listing.fields,
        keepsWhetherMorePages: true,
      );
      expect(
        jsonEncode(encodeResponseBodyRule(paging)),
        '{"rule":"jsonFields","fields":{"value":{"folder":{"childCount":true},'
        '"name":true,"size":true}},"morePages":true}',
      );
      expect(
        decodeResponseBodyRule(
          JsonValue.parse(
            jsonDecode(jsonEncode(encodeResponseBodyRule(paging))),
          ),
        ),
        paging,
      );
      expect(
        decodeResponseBodyRule(
          JsonValue.parse(
            jsonDecode(jsonEncode(encodeResponseBodyRule(_listing))),
          ),
        ),
        _listing,
      );
    });
  });

  test('a path reads as keys and positions from the top', () {
    expect('${_at(['value', 3, 'folder'])}', r'$.value[3].folder');
    expect('${JsonPath.top}', r'$');
  });
}
