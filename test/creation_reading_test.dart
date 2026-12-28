import 'dart:convert';

import 'package:checked_json/checked_json.dart';
import 'package:is_outcome_vocabulary/is_outcome_vocabulary.dart';
import 'package:is_web_address_vocabulary/is_web_address_vocabulary.dart';
import 'package:is_web_request_vocabulary/is_web_request_vocabulary.dart';
import 'package:test/test.dart';

JsonPath _path(List<Object> steps) => JsonPath([
  for (final step in steps)
    switch (step) {
      final String name => JsonKey(JsonFieldName.parse(name)!),
      final int index => JsonIndex.of(index)!,
      _ => fail('not a step: $step'),
    },
]);

RefusingStatus _refusing(int code) => RefusingStatus.parse(code)!;

/// [CreationReadingRule.of], for paths a test knows it accepts.
CreationReadingRule _rule({
  required Iterable<RefusingStatus> refusingStatuses,
  OkField? okField,
  required JsonPath createdAt,
}) =>
    CreationReadingRule.of(
      refusingStatuses: refusingStatuses,
      okField: okField,
      createdAt: createdAt,
    ) ??
    fail('refused: $createdAt');

/// Teams: every 4xx a refusal, the id at `id`.
final _teams = _rule(
  refusingStatuses: [for (var code = 400; code < 500; code++) _refusing(code)],
  createdAt: _path(['id']),
);

SiteReason _site(String text) => SiteReason.parse(text)!;

/// The shape of the secret an approval button carries.
final _buttonSecret = 'f00dfeed' * 8;

/// Slack: only 429 a refusal, `ok` and `error` in a 2xx, the id at `ts`;
/// `channel_not_found`, `not_in_channel` and `rate_limited` mean nothing
/// was posted; any other reason may come after the message posted.
final _slack = _rule(
  refusingStatuses: [_refusing(429)],
  okField: OkField(
    _path(['ok']),
    reason: ReasonField(
      _path(['error']),
      refusedWhen: [
        _site('channel_not_found'),
        _site('not_in_channel'),
        _site('rate_limited'),
      ],
    ),
  ),
  createdAt: _path(['ts']),
);

Outcome<WebResponse> _ok(String body, {int code = 200, Origin? via}) => Ran(
  SuccessfulResponse(
    switch (ResponseStatus.parse(code)) {
      final SuccessfulStatus status => status,
      _ => fail('not a 2xx: $code'),
    },
    body: TextBody(body),
    redirects: [?via],
  ),
);

Outcome<WebResponse> _failed(int code, {String? because}) => Ran(
  UnsuccessfulResponse(switch (ResponseStatus.parse(code)) {
    final UnsuccessfulStatus status => status,
    _ => fail('not unsuccessful: $code'),
  }, refusedBecause: because == null ? null : _site(because)),
);

/// A request whose answer never came: the connection dropped or timed out.
const Outcome<WebResponse> _timedOut = StoppedPartway(
  why: 'timed out',
  done: null,
);

List<String>? _ids(Outcome<List<CreatedId>> outcome) => switch (outcome) {
  Ran(:final output) => [for (final id in output) id.value],
  StoppedPartway(:final done) =>
    done == null ? null : [for (final id in done) id.value],
  NothingRan() => fail('nothing ran: no ids'),
};

void main() {
  group('SiteReason', () {
    test('is 1 to 48 letters, digits, "_", "." or "-"', () {
      for (final text in [
        'x' * 48,
        'channel_not_found',
        'ConversationNotFound',
        'invalid-request.v2',
        '190',
      ]) {
        expect(SiteReason.parse(text)?.text, text);
      }
      for (final text in [
        '',
        'x' * 49,
        'two words',
        'channel_not_found\n',
        '\nchannel_not_found',
        'a:b',
        'a/b',
        'é',
        '😀',
      ]) {
        expect(SiteReason.parse(text), isNull, reason: text);
      }
    });

    test('is never a 64-character button secret, in hex or base64url', () {
      expect(SiteReason.parse(_buttonSecret), isNull);
      expect(SiteReason.parse('${_buttonSecret.substring(0, 60)}-_.x'), isNull);
    });
  });

  group('RefusingStatus', () {
    test('is only 400 to 499', () {
      expect(RefusingStatus.parse(399), isNull);
      expect(RefusingStatus.parse(400)?.code, 400);
      expect(RefusingStatus.parse(499)?.code, 499);
      expect(RefusingStatus.parse(500), isNull);
      expect(RefusingStatus.parse(503), isNull);
    });
  });

  group('outcomeOf', () {
    test('every request created something: Ran, ids in order', () {
      final outcome = _teams.outcomeOf([
        _ok('{"id": "a"}', code: 201),
        _ok('{"id": 42}', code: 201),
      ]);
      expect(outcome, isA<Ran<List<CreatedId>>>());
      expect(_ids(outcome), ['a', '42']);
    });

    test('reads an id down a path through a list', () {
      final rule = _rule(
        refusingStatuses: const [],
        createdAt: _path(['messages', 0, 'id']),
      );
      expect(_ids(rule.outcomeOf([_ok('{"messages": [{"id": "m1"}]}')])), [
        'm1',
      ]);
    });

    test('a named 4xx on the only request: NothingRan, with its reason', () {
      final outcome = _teams.outcomeOf([_failed(403, because: 'forbidden')]);
      expect(outcome, isA<NothingRan>());
      expect((outcome as NothingRan).why, 'refused: 403 forbidden');
    });

    test('a request the driver never sent: NothingRan', () {
      final outcome = _teams.outcomeOf([const NothingRan('account refused')]);
      expect(outcome, isA<NothingRan>());
    });

    test('no request: NothingRan', () {
      expect(_teams.outcomeOf(const []), isA<NothingRan>());
    });

    test('only a named refusal is ever NothingRan, for every status', () {
      for (var code = 100; code < 600; code++) {
        final response = switch (ResponseStatus.parse(code)) {
          final UnsuccessfulStatus status => Ran(UnsuccessfulResponse(status)),
          final SuccessfulStatus status => Ran(
            SuccessfulResponse(status, body: const TextBody('{}')),
          ),
          final RedirectStatus status => Ran(
            RedirectNotFollowedResponse(
              status,
              const NoHop(WhyNoHop.noLocation),
            ),
          ),
          null => fail('$code'),
        };
        final outcome = _teams.outcomeOf([response]);
        expect(
          outcome is NothingRan,
          code >= 400 && code < 500,
          reason: '$code',
        );
      }
    });

    test('a 4xx the rule does not name: StoppedPartway', () {
      final outcome = _slack.outcomeOf([_failed(403)]);
      expect(outcome, isA<StoppedPartway<List<CreatedId>>>());
      expect(_ids(outcome), isEmpty);
    });

    test('a 5xx: StoppedPartway, never NothingRan', () {
      expect(
        _teams.outcomeOf([_failed(503)]),
        isA<StoppedPartway<List<CreatedId>>>(),
      );
    });

    test('a timeout: StoppedPartway, never NothingRan', () {
      expect(
        _teams.outcomeOf([_timedOut]),
        isA<StoppedPartway<List<CreatedId>>>(),
      );
    });

    test('a 2xx with no id where the rule says: StoppedPartway', () {
      for (final body in [
        '{}',
        '{"id": ""}',
        '{"id": null}',
        '{"id": 1.5}',
        '{"id": {"v": "a"}}',
        '{"id": ["a"]}',
        '["a"]',
      ]) {
        expect(
          _teams.outcomeOf([_ok(body)]),
          isA<StoppedPartway<List<CreatedId>>>(),
          reason: body,
        );
      }
    });

    test('a 2xx whose body is not JSON, or not one: StoppedPartway', () {
      for (final body in [
        '',
        'ok',
        '{"id": "a"} x',
        '{"id": "a", "id": "b"}',
      ]) {
        expect(
          _teams.outcomeOf([_ok(body)]),
          isA<StoppedPartway<List<CreatedId>>>(),
          reason: body,
        );
      }
    });

    test('a refusal in a body checked_json refuses is never NothingRan', () {
      for (final extra in [
        '"n": 9007199254740993',
        r'"x": "￿"',
        r'"x": "\uDEAD"',
      ]) {
        final outcome = _slack.outcomeOf([
          _ok('{"ok": false, "error": "channel_not_found", $extra}'),
        ]);
        expect(outcome, isA<StoppedPartway<List<CreatedId>>>(), reason: extra);
        expect(
          (outcome as StoppedPartway).why,
          '200 with a body that is not JSON checked_json reads',
        );
      }
    });

    test('a 2xx with no text body kept: StoppedPartway', () {
      for (final body in [
        const NoBody(),
        const BodyNotJson(),
        BodyDoesNotFitFields(JsonPath.top),
        const BodyTooLargeToRecord(),
      ]) {
        final response = Ran<WebResponse>(
          SuccessfulResponse(switch (ResponseStatus.parse(200)) {
            final SuccessfulStatus status => status,
            _ => fail('200'),
          }, body: body),
        );
        expect(
          _teams.outcomeOf([response]),
          isA<StoppedPartway<List<CreatedId>>>(),
        );
      }
    });

    test('a 2xx after a redirect is not read: StoppedPartway', () {
      final outcome = _teams.outcomeOf([
        _ok('{"id": "a"}', via: Origin.parse('https://cdn.example')!),
      ]);
      expect(outcome, isA<StoppedPartway<List<CreatedId>>>());
    });

    group('ok field', () {
      test('true: the id is read', () {
        expect(_ids(_slack.outcomeOf([_ok('{"ok": true, "ts": "1.2"}')])), [
          '1.2',
        ]);
      });

      test('false: NothingRan, with the site reason', () {
        final outcome = _slack.outcomeOf([
          _ok('{"ok": false, "error": "channel_not_found"}'),
        ]);
        expect(outcome, isA<NothingRan>());
        expect((outcome as NothingRan).why, contains('channel_not_found'));
      });

      test('false with no reason: StoppedPartway', () {
        for (final body in [
          '{"ok": false}',
          '{"ok": false, "error": ""}',
          '{"ok": false, "error": 1}',
        ]) {
          expect(
            _slack.outcomeOf([_ok(body)]),
            isA<StoppedPartway<List<CreatedId>>>(),
            reason: body,
          );
        }
      });

      test('a reason that is no code word is said to be one, not quoted', () {
        for (final text in [
          _buttonSecret,
          'tok ${_buttonSecret.substring(0, 30)}',
          'tok' * 300,
        ]) {
          for (final id in [null, '1.2']) {
            final outcome = _slack.outcomeOf([
              _ok(jsonEncode({'ok': false, 'error': text, 'ts': ?id})),
            ]);
            final why = (outcome as StoppedPartway<List<CreatedId>>).why;
            expect(why, contains('a reason that is no code word, not kept'));
            expect(why, isNot(contains('tok')));
            expect(why, isNot(contains(_buttonSecret.substring(0, 8))));
          }
        }
      });

      test('false with a reason not listed: StoppedPartway', () {
        for (final reason in [
          'internal_error',
          'fatal_error',
          'a_code_slack_adds_later',
          'Channel_Not_Found',
          'channel',
        ]) {
          final outcome = _slack.outcomeOf([
            _ok('{"ok": false, "error": "$reason"}'),
          ]);
          expect(
            outcome,
            isA<StoppedPartway<List<CreatedId>>>(),
            reason: reason,
          );
          final stopped = outcome as StoppedPartway<List<CreatedId>>;
          expect(stopped.why, contains(reason));
          expect(stopped.done, isEmpty);
        }
      });

      test('false with a listed reason: NothingRan', () {
        for (final reason in [
          'channel_not_found',
          'not_in_channel',
          'rate_limited',
        ]) {
          expect(
            _slack.outcomeOf([
              _ok(jsonEncode({'ok': false, 'error': reason})),
            ]),
            isA<NothingRan>(),
            reason: reason,
          );
        }
      });

      test('a body reason over the bound is not cut to match a listed one', () {
        final long = 'x' * (SiteReason.mostCharacters + 1);
        final rule = _rule(
          refusingStatuses: const [],
          okField: OkField(
            _path(['ok']),
            reason: ReasonField(
              _path(['error']),
              refusedWhen: [_site(long.substring(1))],
            ),
          ),
          createdAt: _path(['ts']),
        );
        expect(
          rule.outcomeOf([
            _ok(jsonEncode({'ok': false, 'error': long})),
          ]),
          isA<StoppedPartway<List<CreatedId>>>(),
        );
      });

      test('false with no reason field, or none listed: StoppedPartway', () {
        for (final okField in [
          OkField(_path(['ok'])),
          OkField(
            _path(['ok']),
            reason: ReasonField(_path(['error']), refusedWhen: const []),
          ),
        ]) {
          final outcome = _rule(
            refusingStatuses: const [],
            okField: okField,
            createdAt: _path(['ts']),
          ).outcomeOf([_ok('{"ok": false, "error": "channel_not_found"}')]);
          expect(outcome, isA<StoppedPartway<List<CreatedId>>>());
        }
      });

      test('a reason not listed carries the reason in why', () {
        final outcome = _rule(
          refusingStatuses: const [],
          okField: OkField(
            _path(['ok']),
            reason: ReasonField(_path(['error']), refusedWhen: const []),
          ),
          createdAt: _path(['ts']),
        ).outcomeOf([_ok('{"ok": false, "error": "channel_not_found"}')]);
        expect(
          (outcome as StoppedPartway<List<CreatedId>>).why,
          contains('channel_not_found'),
        );
      });

      test('false beside an id, even with a listed reason: the id kept', () {
        final outcome = _slack.outcomeOf([
          _ok('{"ok": false, "error": "channel_not_found", "ts": "1.2"}'),
        ]);
        expect(outcome, isA<StoppedPartway<List<CreatedId>>>());
        expect(_ids(outcome), ['1.2']);
        expect(
          (outcome as StoppedPartway<List<CreatedId>>).why,
          contains('false beside an id: channel_not_found'),
        );
      });

      test('missing or of the wrong type: StoppedPartway', () {
        for (final body in [
          '{"ts": "1.2"}',
          '{"ok": "false", "ts": "1.2"}',
          '{"ok": 0, "ts": "1.2"}',
          '{"ok": null, "ts": "1.2"}',
        ]) {
          expect(
            _slack.outcomeOf([_ok(body)]),
            isA<StoppedPartway<List<CreatedId>>>(),
            reason: body,
          );
        }
      });
    });

    group('several requests', () {
      test(
        'posted, then a named refusal: StoppedPartway with the first id',
        () {
          final outcome = _teams.outcomeOf([
            _ok('{"id": "a"}', code: 201),
            _failed(403),
          ]);
          expect(outcome, isA<StoppedPartway<List<CreatedId>>>());
          expect(_ids(outcome), ['a']);
        },
      );

      test('posted, then ok false: StoppedPartway with the first id', () {
        final outcome = _slack.outcomeOf([
          _ok('{"ok": true, "ts": "1"}'),
          _ok('{"ok": false, "error": "rate_limited"}'),
        ]);
        expect(outcome, isA<StoppedPartway<List<CreatedId>>>());
        expect(_ids(outcome), ['1']);
      });

      test('posted, then never sent: StoppedPartway with the first id', () {
        final outcome = _teams.outcomeOf([
          _ok('{"id": "a"}'),
          const NothingRan('account refused'),
        ]);
        expect(outcome, isA<StoppedPartway<List<CreatedId>>>());
        expect(_ids(outcome), ['a']);
      });

      test('posted, then a timeout: StoppedPartway with the first id', () {
        final outcome = _teams.outcomeOf([_ok('{"id": "a"}'), _timedOut]);
        expect(outcome, isA<StoppedPartway<List<CreatedId>>>());
        expect(_ids(outcome), ['a']);
      });

      test('ids after a request that created nothing are kept too', () {
        final outcome = _teams.outcomeOf([
          _ok('{"id": "a"}'),
          _failed(503),
          _ok('{"id": "c"}'),
        ]);
        expect(outcome, isA<StoppedPartway<List<CreatedId>>>());
        expect(_ids(outcome), ['a', 'c']);
      });

      test('refused, then posted: StoppedPartway with the later id', () {
        final outcome = _teams.outcomeOf([_failed(403), _ok('{"id": "b"}')]);
        expect(outcome, isA<StoppedPartway<List<CreatedId>>>());
        expect(_ids(outcome), ['b']);
      });

      test('posted, then a reason not listed: StoppedPartway', () {
        final outcome = _slack.outcomeOf([
          _ok('{"ok": true, "ts": "1.1"}'),
          _ok('{"ok": false, "error": "fatal_error"}'),
        ]);
        expect(outcome, isA<StoppedPartway<List<CreatedId>>>());
        expect(_ids(outcome), ['1.1']);
        expect(
          (outcome as StoppedPartway<List<CreatedId>>).why,
          contains(
            'request 2: 200, \$.ok false: fatal_error, '
            'not a reason the rule names a refusal',
          ),
        );
      });

      test('refused, then a reason not listed: StoppedPartway', () {
        expect(
          _slack.outcomeOf([
            _ok('{"ok": false, "error": "channel_not_found"}'),
            _ok('{"ok": false, "error": "internal_error"}'),
          ]),
          isA<StoppedPartway<List<CreatedId>>>(),
        );
      });

      test('every request a named refusal: NothingRan', () {
        expect(
          _teams.outcomeOf([_failed(403), _failed(404)]),
          isA<NothingRan>(),
        );
      });

      test('refused and timed out, nothing created: StoppedPartway', () {
        final outcome = _teams.outcomeOf([_failed(403), _timedOut]);
        expect(outcome, isA<StoppedPartway<List<CreatedId>>>());
        expect(_ids(outcome), isEmpty);
      });

      test('says which requests created nothing', () {
        final outcome = _teams.outcomeOf([_ok('{"id": "a"}'), _failed(503)]);
        expect((outcome as StoppedPartway).why, startsWith('request 2: 503'));
      });
    });

    test('ok false beside an id: StoppedPartway, the id kept', () {
      final outcome = _slack.outcomeOf([_ok('{"ok": false, "ts": "1.2"}')]);
      expect(outcome, isA<StoppedPartway<List<CreatedId>>>());
      expect(_ids(outcome), ['1.2']);
    });

    test('ok not a boolean beside an id: StoppedPartway, the id kept', () {
      for (final body in ['{"ts": "1.2"}', '{"ok": "true", "ts": "1.2"}']) {
        final outcome = _slack.outcomeOf([_ok(body)]);
        expect(outcome, isA<StoppedPartway<List<CreatedId>>>(), reason: body);
        expect(_ids(outcome), ['1.2'], reason: body);
      }
    });

    test("a driver's StoppedPartway is read for its id, and stays unknown", () {
      final finished = SuccessfulResponse(switch (ResponseStatus.parse(201)) {
        final SuccessfulStatus status => status,
        _ => fail('201'),
      }, body: const TextBody('{"id": "a"}'));
      final outcome = _teams.outcomeOf([
        StoppedPartway(why: 'body over the limit', done: finished),
      ]);
      expect(outcome, isA<StoppedPartway<List<CreatedId>>>());
      expect(_ids(outcome), ['a']);
    });
  });

  group('whatWouldFixIt', () {
    const waitRefused = NothingRan(
      'rate limited',
      whatWouldFixIt: WhatWouldFixIt.wait,
    );
    const setupRefused = NothingRan(
      'key revoked',
      whatWouldFixIt: WhatWouldFixIt.changeSetup,
    );
    const waitStopped = StoppedPartway<WebResponse>(
      why: 'overloaded',
      done: null,
      whatWouldFixIt: WhatWouldFixIt.wait,
    );

    WhatWouldFixIt? fixOf(Outcome<List<CreatedId>> outcome) =>
        switch (outcome) {
          NothingRan(:final whatWouldFixIt) => whatWouldFixIt,
          StoppedPartway(:final whatWouldFixIt) => whatWouldFixIt,
          Ran() => fail('ran: no whatWouldFixIt'),
        };

    test('one request: passed through, whichever outcome it was', () {
      expect(fixOf(_teams.outcomeOf([waitRefused])), WhatWouldFixIt.wait);
      expect(fixOf(_teams.outcomeOf([waitStopped])), WhatWouldFixIt.wait);
      expect(fixOf(_teams.outcomeOf([_timedOut])), isNull);
    });

    for (final fix in WhatWouldFixIt.values) {
      test('${fix.name}: carried when it is the only fix, and dropped '
          'beside another', () {
        final refused = NothingRan('refused', whatWouldFixIt: fix);
        final stopped = StoppedPartway<WebResponse>(
          why: 'stopped',
          done: null,
          whatWouldFixIt: fix,
        );
        expect(fixOf(_teams.outcomeOf([refused])), fix);
        expect(fixOf(_teams.outcomeOf([refused, stopped])), fix);
        for (final other in WhatWouldFixIt.values) {
          if (other == fix) continue;
          final differs = NothingRan('differs', whatWouldFixIt: other);
          expect(fixOf(_teams.outcomeOf([refused, differs])), isNull);
        }
      });
    }

    test('every failed request agrees: kept', () {
      expect(
        fixOf(_teams.outcomeOf([waitRefused, waitStopped])),
        WhatWouldFixIt.wait,
      );
    });

    test('a request that created something does not count against it', () {
      final outcome = _teams.outcomeOf([
        _ok('{"id": "a"}', code: 201),
        waitRefused,
      ]);
      expect(_ids(outcome), ['a']);
      expect(fixOf(outcome), WhatWouldFixIt.wait);
    });

    test('failed requests that differ: none, not one picked', () {
      expect(fixOf(_teams.outcomeOf([waitRefused, setupRefused])), isNull);
      expect(fixOf(_teams.outcomeOf([setupRefused, waitRefused])), isNull);
    });

    test('a failed request that gives none: none', () {
      expect(fixOf(_teams.outcomeOf([waitRefused, _timedOut])), isNull);
    });

    test('a response read as refused gives none', () {
      expect(fixOf(_teams.outcomeOf([waitRefused, _failed(403)])), isNull);
    });
  });

  group('keeps', () {
    /// [body] as the driver hands it on under [rule]'s own keep.
    Outcome<WebResponse> keptBy(CreationReadingRule rule, String body) =>
        switch (rule.keeps.keepFrom(utf8.encode(body))) {
          final TextBody kept => _ok(kept.text),
          final other => fail('not kept: $other'),
        };

    test('holds every field the rule reads, and only those', () {
      final kept = _slack.keeps.keepFrom(
        utf8.encode(
          '{"ok": false, "error": "no", "ts": null, "token": "secret", '
          '"big": 123456789012345678901234567890}',
        ),
      );
      expect(jsonDecode((kept as TextBody).text), {
        'error': 'no',
        'ok': false,
        'ts': null,
      });
    });

    test('reads under the derived keep as under the whole body', () {
      final cases = [
        (_teams, '{"id": "a", "extra": {"deep": [1, 2]}}', ['a']),
        (
          _slack,
          '{"ok": true, "ts": "1.2", "message": {"text": "hi"}}',
          ['1.2'],
        ),
        (
          _rule(
            refusingStatuses: const [],
            createdAt: _path(['messages', 0, 'id']),
          ),
          '{"messages": [{"id": "m1", "x": 1}, {"id": "m2"}]}',
          ['m1'],
        ),
        (
          _rule(refusingStatuses: const [], createdAt: _path([0, 'id'])),
          '[{"id": 7, "y": true}]',
          ['7'],
        ),
      ];
      for (final (rule, body, ids) in cases) {
        expect(_ids(rule.outcomeOf([keptBy(rule, body)])), ids, reason: body);
        expect(_ids(rule.outcomeOf([_ok(body)])), ids, reason: body);
      }
    });

    test('a refusal reads the same under the derived keep', () {
      final outcome = _slack.outcomeOf([
        keptBy(_slack, '{"ok": false, "error": "rate_limited", "x": 1}'),
      ]);
      expect((outcome as NothingRan).why, contains('rate_limited'));
    });

    test('of refuses paths no one set of kept fields can hold', () {
      final refused = <(JsonPath, OkField?)>[
        (JsonPath.top, null),
        (_path(['ids', 0]), null),
        (_path(['a', 0, 0, 'b']), null),
        (_path(['a', 'b']), OkField(_path(['a']))),
        (
          _path(['a']),
          OkField(
            _path(['ok']),
            reason: ReasonField(_path(['a', 'b']), refusedWhen: const []),
          ),
        ),
        // `a` read as a list for one path and as an object for the other.
        (_path(['a', 0, 'b']), OkField(_path(['a', 'b']))),
        // The top read as a list for one path and as an object for the other.
        (_path([0, 'id']), OkField(_path(['ok']))),
      ];
      for (final (createdAt, okField) in refused) {
        expect(
          CreationReadingRule.of(
            refusingStatuses: const [],
            okField: okField,
            createdAt: createdAt,
          ),
          isNull,
          reason: '$createdAt $okField',
        );
      }
    });

    test('of accepts one field read twice, and positions on the way', () {
      expect(
        CreationReadingRule.of(
          refusingStatuses: const [],
          okField: OkField(
            _path(['r', 0, 'ok']),
            reason: ReasonField(_path(['r', 1, 'ok']), refusedWhen: const []),
          ),
          createdAt: _path(['r', 0, 'id']),
        ),
        isNotNull,
      );
    });
  });

  group('wire', () {
    CreationReadingRule overTheWire(CreationReadingRule rule) =>
        CreationReadingRule.fromJson(
          JsonValue.decode(jsonEncode(rule.toJson())),
        );

    test('round-trips, with and without an ok field', () {
      for (final rule in [
        _teams,
        _slack,
        _rule(
          refusingStatuses: [_refusing(429)],
          okField: OkField(_path(['ok'])),
          createdAt: _path(['messages', 0, 'id']),
        ),
        _rule(
          refusingStatuses: const [],
          okField: OkField(
            _path(['ok']),
            reason: ReasonField(_path(['e']), refusedWhen: const []),
          ),
          createdAt: _path(['id']),
        ),
      ]) {
        expect(overTheWire(rule), rule);
      }
    });

    test('writes statuses sorted, and paths as keys and positions', () {
      final rule = _rule(
        refusingStatuses: [_refusing(429), _refusing(400)],
        okField: OkField(
          _path(['ok']),
          reason: ReasonField(
            _path(['error']),
            refusedWhen: [_site('not_in_channel'), _site('channel_not_found')],
          ),
        ),
        createdAt: _path(['messages', 0, 'id']),
      );
      expect(rule.toJson(), {
        'refusingStatuses': [400, 429],
        'ok': {
          'at': ['ok'],
          'reason': {
            'at': ['error'],
            'refusedWhen': ['channel_not_found', 'not_in_channel'],
          },
        },
        'createdAt': ['messages', 0, 'id'],
      });
    });

    Object? refusal(String text) {
      try {
        CreationReadingRule.fromJson(JsonValue.decode(text));
      } on JsonFieldException catch (e) {
        return e.message;
      }
      return fail('read: $text');
    }

    test('refuses what a rule cannot be, naming the field', () {
      final refusals = {
        '{"refusingStatuses": [503], "createdAt": ["id"]}':
            'refusingStatuses[0]',
        '{"refusingStatuses": [429, 429], "createdAt": ["id"]}':
            'refusingStatuses[1]',
        '{"refusingStatuses": [], "createdAt": [""]}': 'createdAt[0]',
        '{"refusingStatuses": [], "createdAt": ["a@b"]}': 'createdAt[0]',
        '{"refusingStatuses": [], "createdAt": [-1]}': 'createdAt[0]',
        '{"refusingStatuses": [], "createdAt": [true]}': 'createdAt[0]',
        '{"refusingStatuses": [], "createdAt": "id"}': 'createdAt',
        '{"refusingStatuses": []}': 'createdAt',
        '{"createdAt": ["id"]}': 'refusingStatuses',
        '{"refusingStatuses": [], "createdAt": ["id"], "ok": {}}': 'ok.at',
        '{"refusingStatuses": [], "createdAt": []}': 'kept JSON fields',
        '{"refusingStatuses": [], "createdAt": ["id"], '
                '"ok": {"at": ["ok"], "reason": {}}}':
            'ok.reason.at',
        '{"refusingStatuses": [], "createdAt": ["id"], '
                '"ok": {"at": ["ok"], "reason": {"at": ["e"], '
                '"refusedWhen": [""]}}}':
            'ok.reason.refusedWhen[0]',
        '{"refusingStatuses": [], "createdAt": ["id"], '
                '"ok": {"at": ["ok"], "reason": {"at": ["e"], '
                '"refusedWhen": ["a", "a"]}}}':
            'ok.reason.refusedWhen[1]',
        '{"refusingStatuses": [], "createdAt": ["id"], '
                '"ok": {"at": ["ok"], "reason": {"at": ["e"], '
                '"refusedWhen": [1]}}}':
            'ok.reason.refusedWhen[0]',
        '{"refusingStatuses": [], "createdAt": ["id"], '
                '"ok": {"at": ["ok"], "reason": {"at": ["e"], '
                '"refusedWhen": "a"}}}':
            'ok.reason.refusedWhen',
        '{"refusingStatuses": [], "createdAt": ["id"], '
                '"ok": {"at": ["ok"], "reason": {"at": ["e"]}}}':
            'ok.reason.refusedWhen',
        '{"refusingStatuses": [], "createdAt": ["id"], '
                '"ok": {"at": ["ok"], "reason": {"at": ["id", "x"], '
                '"refusedWhen": []}}}':
            'kept JSON fields',
        '{"refusingStatuses": [], "createdAt": ["a", "b"], '
                '"ok": {"at": ["a"]}}':
            'kept JSON fields',
      };
      for (final MapEntry(key: text, value: field) in refusals.entries) {
        expect(refusal(text), contains(field), reason: text);
      }
    });

    test('refuses a field it does not have, without naming it', () {
      final message = refusal(
        '{"refusingStatuses": [], "createdAt": ["id"], "secretKey": 1}',
      );
      expect(message, isNot(contains('secretKey')));
      expect(
        refusal(
          '{"refusingStatuses": [], "createdAt": ["id"], '
          '"ok": {"at": [], "secretKey": 1}}',
        ),
        isNot(contains('secretKey')),
      );
      expect(
        refusal(
          '{"refusingStatuses": [], "createdAt": ["id"], '
          '"ok": {"at": ["ok"], "reason": {"at": ["e"], "refusedWhen": [], '
          '"secretKey": 1}}}',
        ),
        isNot(contains('secretKey')),
      );
      // An unknown key in ok is refused, not ignored.
      expect(
        refusal(
          '{"refusingStatuses": [], "createdAt": ["id"], '
          '"ok": {"at": ["ok"], "reasonAt": ["error"]}}',
        ),
        isNotNull,
      );
    });

    test('reads an empty refusedWhen, and writes it back', () {
      const text =
          '{"refusingStatuses": [], "ok": {"at": ["ok"], '
          '"reason": {"at": ["e"], "refusedWhen": []}}, "createdAt": ["id"]}';
      final rule = CreationReadingRule.fromJson(JsonValue.decode(text));
      expect(rule.toJson(), JsonValue.decode(text));
    });

    test('refuses a reason over the bound, naming the bound it holds', () {
      String rule(String reason) =>
          '{"refusingStatuses": [], "createdAt": ["id"], '
          '"ok": {"at": ["ok"], "reason": {"at": ["e"], '
          '"refusedWhen": ["$reason"]}}}';
      final atBound = 'x' * SiteReason.mostCharacters;
      expect(
        CreationReadingRule.fromJson(JsonValue.decode(rule(atBound))),
        isA<CreationReadingRule>(),
      );
      expect(
        refusal(rule('${atBound}x')),
        contains('1 to ${SiteReason.mostCharacters} letters'),
      );
    });

    test('never repeats a refused value', () {
      expect(
        refusal('{"refusingStatuses": [], "createdAt": ["tok@en"]}'),
        isNot(contains('tok@en')),
      );
      final long = 'tok' * 100;
      expect(
        refusal(
          '{"refusingStatuses": [], "createdAt": ["id"], '
          '"ok": {"at": ["ok"], "reason": {"at": ["e"], '
          '"refusedWhen": ["$long"]}}}',
        ),
        isNot(contains('tok')),
      );
    });
  });
}
