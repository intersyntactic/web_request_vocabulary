import 'dart:convert';
import 'dart:typed_data';

import 'package:checked_json/checked_json.dart';
import 'package:is_account_vocabulary/is_account_vocabulary.dart';
import 'package:is_media_type/is_media_type.dart';
import 'package:is_web_address_vocabulary/is_web_address_vocabulary.dart';
import 'package:is_web_request_vocabulary/is_web_request_vocabulary.dart';
import 'package:test/test.dart';

/// [RedirectsTo.of] [sites], each an https site.
RedirectsTo? _redirectsTo(List<Origin> sites) =>
    RedirectsTo.of([for (final site in sites) HttpsOrigin.of(site)!]);

/// [GrantedRequest.under] [redirects], keeping the whole body.
GrantedRequest? _keepingWholeBody(
  ProposedRequest proposed,
  RedirectRule redirects,
) => GrantedRequest.under(proposed, redirects, keeps: const KeepsWholeBody());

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

/// [json] as a map, or null when it is not one.
Map<String, Object?>? _asMap(Object? json) => switch (json) {
  final Map<String, Object?> map => map,
  _ => null,
};

/// A refusal of the field at [path], whatever it says it wanted.
Matcher _refusing(String path) =>
    throwsA(isA<JsonFieldException>().having((e) => '${e.path}', 'path', path));

/// A refusal of the field at [path], saying it should have been [wanted].
Matcher _refusedAs(String path, String wanted) => throwsA(
  isA<JsonFieldException>()
      .having((e) => '${e.path}', 'path', path)
      .having((e) => e.wanted, 'wanted', wanted),
);

/// A refusal of an object carrying a field its decoder doesn't read.
final _unexpectedKey = throwsA(
  isA<JsonFieldException>().having(
    (e) => e.message,
    'message',
    contains('is not limited to the fields its decoder reads'),
  ),
);

SuccessfulStatus _successful(int code) => switch (ResponseStatus.parse(code)) {
  final SuccessfulStatus s => s,
  _ => fail('$code is not successful'),
};

UnsuccessfulStatus _unsuccessful(int code) =>
    switch (ResponseStatus.parse(code)) {
      final UnsuccessfulStatus s => s,
      _ => fail('$code is not unsuccessful'),
    };

RedirectStatus _redirect(int code) => switch (ResponseStatus.parse(code)) {
  final RedirectStatus s => s,
  _ => fail('$code is not a redirect'),
};

/// [body]'s text, or null when it is not a text body.
String? _textOf(RequestBody? body) => switch (body) {
  TextRequestBody(:final text) => text,
  BuiltFile() || null => null,
};

void main() {
  final origin = Origin.parse('https://api.example.com')!;
  final under = AddressPrefix.of(origin, PathPrefix.parse('/v1/')!);
  final proposed = ProposedRequest.change(
    origin,
    method: ChangingMethod.post,
    path: WebPath.parse('/v1/messages?x=1')!,
    account: Account.parse('some-bot'),
    body: TextRequestBody.of('{"text":"hi"}', MediaType.json)!,
    keep: BodyToKeep.text,
  );

  group('Method', () {
    for (final method in Method.values) {
      test('round-trips $method', () {
        expect(decodeMethod(JsonValue.parse(encodeMethod(method))), method);
      });
    }

    test('refuses an unknown method', () {
      expect(
        () => decodeMethod(JsonValue.parse('fetch')),
        throwsFormatException,
      );
    });
  });

  test('a refusal names the field from where the caller\'s read began', () {
    final entry = JsonObject.decode(
      jsonEncode({
        'request': {...?_asMap(encodeProposedRequest(proposed)), 'body': 'hi'},
      }),
    );
    expect(
      () => decodeProposedRequest(entry.value('request')),
      _refusedAs('request.body', 'an object'),
    );
  });

  group('ProposedRequest', () {
    test('round-trips every field', () {
      final decoded = decodeProposedRequest(
        _overTheWire(encodeProposedRequest(proposed)),
      );
      expect(decoded.origin, proposed.origin);
      expect(decoded.method, proposed.method);
      expect(decoded.path, proposed.path);
      expect(decoded.account, proposed.account);
      expect(_textOf(decoded.body), _textOf(proposed.body));
      expect(decoded.body?.contentType, MediaType.json);
      expect(decoded.keep, proposed.keep);
    });

    test('round-trips the defaults', () {
      final decoded = decodeProposedRequest(
        _overTheWire(encodeProposedRequest(ProposedRequest.get(origin))),
      );
      expect(decoded.method, Method.get);
      expect(decoded.path, WebPath.root);
      expect(decoded.account, isNull);
      expect(decoded.body, isNull);
      expect(decoded.keep, BodyToKeep.none);
    });

    test('refuses a 0.1 header map rather than dropping it', () {
      expect(
        () => decodeProposedRequest(
          _with(encodeProposedRequest(proposed), {
            'headers': {'host': 'evil.example'},
          }),
        ),
        _unexpectedKey,
      );
    });

    test('refuses a proposal that claims a grant', () {
      expect(
        () => decodeProposedRequest(
          _with(encodeProposedRequest(proposed), {
            'redirects': {'rule': 'none'},
          }),
        ),
        _unexpectedKey,
      );
    });

    test('refuses a misspelt field', () {
      expect(
        () => decodeProposedRequest(
          _with(encodeProposedRequest(proposed), {'acount': 'some-bot'}),
        ),
        _unexpectedKey,
      );
    });

    test('refuses a body whose content type is not a media type', () {
      expect(
        () => decodeProposedRequest(
          _with(encodeProposedRequest(proposed), {
            'body': {'text': '', 'contentType': 'application/jsön'},
          }),
        ),
        _refusedAs('body.contentType', 'a media type'),
      );
    });

    test('refuses a body that is a bare string, as 0.1 wrote it', () {
      expect(
        () => decodeProposedRequest(
          _with(encodeProposedRequest(proposed), {'body': 'hi'}),
        ),
        _refusedAs('body', 'an object'),
      );
    });

    test('refuses a GET carrying a body, without repeating it', () {
      expect(
        () => decodeProposedRequest(
          _with(encodeProposedRequest(proposed), {
            'method': 'get',
            'body': {'text': 'SECRET', 'contentType': 'text/plain'},
          }),
        ),
        throwsA(
          isA<FormatException>()
              .having(
                (e) => e.message,
                'message',
                '`body` is not absent, since a GET carries no body',
              )
              .having((e) => e.toString(), 'text', isNot(contains('SECRET'))),
        ),
      );
    });

    test('Method.changing is the ChangingMethod back, and null for GET', () {
      expect(Method.get.changing, isNull);
      for (final changing in ChangingMethod.values) {
        expect(changing.method.changing, changing);
      }
    });

    for (final method in ChangingMethod.values) {
      test('round-trips a ${method.name} with its body', () {
        final decoded = decodeProposedRequest(
          _overTheWire(
            encodeProposedRequest(
              ProposedRequest.change(
                origin,
                method: method,
                body: TextRequestBody.of('x', MediaType.textPlain)!,
              ),
            ),
          ),
        );
        expect(decoded.method, method.method);
        expect(_textOf(decoded.body), 'x');
      });
    }

    test('a GET read back carries no body', () {
      final decoded = decodeProposedRequest(
        _overTheWire(encodeProposedRequest(ProposedRequest.get(origin))),
      );
      expect(decoded.method, Method.get);
      expect(decoded.body, isNull);
    });
  });

  group('GrantedRequest', () {
    for (final rule in [
      const FollowsNoRedirect(),
      RedirectsStayUnder(under),
      _redirectsTo([Origin.parse('https://tenant.sharepoint.example')!])!,
      _redirectsTo([
        Origin.parse('https://tenant.sharepoint.example')!,
        Origin.parse('https://tenant-my.sharepoint.example')!,
      ])!,
    ]) {
      test('round-trips with ${rule.runtimeType}', () {
        final granted = _keepingWholeBody(proposed, rule)!;
        final decoded = decodeGrantedRequest(
          _overTheWire(encodeGrantedRequest(granted)),
        );
        expect(decoded.redirects, rule);
        expect(decoded.proposed.path, proposed.path);
        expect(decoded.proposed.account, proposed.account);
      });
    }

    test('refuses a grant with no redirect rule', () {
      expect(
        () => decodeGrantedRequest(
          JsonValue.parse(encodeProposedRequest(proposed)),
        ),
        _refusedAs('redirects', 'present'),
      );
    });

    test('refuses a 0.1 grantedPathPrefix', () {
      final granted = _keepingWholeBody(proposed, const FollowsNoRedirect())!;
      expect(
        () => decodeGrantedRequest(
          _with(encodeGrantedRequest(granted), {'grantedPathPrefix': '/'}),
        ),
        _unexpectedKey,
      );
    });

    test('refuses a rule that does not cover the request it grants', () {
      final granted = _keepingWholeBody(proposed, const FollowsNoRedirect())!;
      expect(
        () => decodeGrantedRequest(
          _with(encodeGrantedRequest(granted), {
            'redirects': encodeRedirectRule(
              RedirectsStayUnder(
                AddressPrefix.of(origin, PathPrefix.parse('/v2/')!),
              ),
            ),
          }),
        ),
        _refusedAs('redirects', 'a rule this request can be granted under'),
      );
    });

    test('refuses a rule that redirects to the request\'s own origin', () {
      final granted = _keepingWholeBody(proposed, const FollowsNoRedirect())!;
      expect(
        () => decodeGrantedRequest(
          _with(encodeGrantedRequest(granted), {
            'redirects': encodeRedirectRule(_redirectsTo([origin])!),
          }),
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            '`redirects` is not a rule this request can be granted under',
          ),
        ),
      );
    });
  });

  group('RedirectRule', () {
    test('round-trips "toAnyPublicSite"', () {
      expect(
        decodeRedirectRule(
          _overTheWire(encodeRedirectRule(const RedirectsToAnyPublicSite())),
        ),
        const RedirectsToAnyPublicSite(),
      );
    });

    test('refuses a granted request whose "toAnyPublicSite" rule is paired '
        'with an account', () {
      final granted = _keepingWholeBody(proposed, const FollowsNoRedirect())!;
      expect(
        proposed.account,
        isNotNull,
        reason: 'the fixture goes as an account',
      );
      expect(
        () => decodeGrantedRequest(
          _with(encodeGrantedRequest(granted), {
            'redirects': encodeRedirectRule(const RedirectsToAnyPublicSite()),
          }),
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            '`redirects` is not a rule this request can be granted under',
          ),
        ),
      );
    });

    test('refuses an unknown rule', () {
      expect(
        () => decodeRedirectRule(JsonValue.parse({'rule': 'match'})),
        _refusing('rule'),
      );
    });

    for (final (rule, extra) in [
      ('none', {'under': encodeAddressPrefix(under)}),
      ('none', {'to': 'https://a.example'}),
      (
        'stayUnder',
        {'under': encodeAddressPrefix(under), 'to': 'https://a.example'},
      ),
      (
        'to',
        {
          'to': ['https://a.example'],
          'under': encodeAddressPrefix(under),
        },
      ),
      ('toAnyPublicSite', {'to': 'https://a.example'}),
      ('toAnyPublicSite', {'under': encodeAddressPrefix(under)}),
    ]) {
      test('refuses "$rule" carrying ${extra.keys.join(' and ')}', () {
        expect(
          () => decodeRedirectRule(JsonValue.parse({'rule': rule, ...extra})),
          _unexpectedKey,
        );
      });
    }

    test('refuses "to" naming more than a site', () {
      expect(
        () => decodeRedirectRule(
          JsonValue.parse({
            'rule': 'to',
            'to': ['https://a.example/x?tempauth=t'],
          }),
        ),
        _refusedAs('to[0]', 'an origin'),
      );
    });

    for (final (what, to, says) in [
      (
        'an http site',
        ['https://a.example', 'http://tenant.sharepoint.example'],
        '`to[1]` is not an https site',
      ),
      ('no site', <String>[], '`to` is not a list of one site or more'),
      (
        'one site spelled two ways',
        ['https://127.0.0.1', 'https://2130706433'],
        '`to[1]` is not a site not listed before',
      ),
      (
        'a single site not in a list',
        'https://a.example',
        '`to` is not a list',
      ),
    ]) {
      test('refuses "to" $what', () {
        expect(
          () => decodeRedirectRule(JsonValue.parse({'rule': 'to', 'to': to})),
          throwsA(
            isA<FormatException>().having((e) => e.message, 'message', says),
          ),
        );
      });
    }

    test('writes "to" sorted, so one set has one encoding', () {
      final a = Origin.parse('https://a.example')!;
      final b = Origin.parse('https://b.example')!;
      final written = encodeRedirectRule(_redirectsTo([b, a])!);
      expect(written, encodeRedirectRule(_redirectsTo([a, b])!));
      expect(written, {
        'rule': 'to',
        'to': ['https://a.example', 'https://b.example'],
      });
    });

    test('refuses "stayUnder" with no prefix', () {
      expect(
        () => decodeRedirectRule(JsonValue.parse({'rule': 'stayUnder'})),
        throwsFormatException,
      );
    });
  });

  group('RedirectNotFollowed', () {
    for (final notFollowed in <RedirectNotFollowed>[
      for (final why in WhyHopRefused.values)
        HopRefused(why, to: Origin.parse('https://www.example.org')!),
      for (final why in WhyNoHop.values) NoHop(why),
    ]) {
      test('round-trips $notFollowed', () {
        expect(
          decodeRedirectNotFollowed(
            _overTheWire(encodeRedirectNotFollowed(notFollowed)),
          ),
          notFollowed,
        );
      });
    }

    test('no reason is both one that names a site and one that names none', () {
      expect(
        {for (final w in WhyHopRefused.values) w.name}
            .intersection({for (final w in WhyNoHop.values) w.name}),
        isEmpty,
        reason: 'on the wire a reason is its name alone',
      );
    });

    for (final (what, json, message) in [
      (
        'a reason that names a site, without one',
        <String, Object?>{'why': 'otherOrigin'},
        '`to` is not present',
      ),
      (
        'a reason that names no site, with one',
        <String, Object?>{'why': 'noLocation', 'to': 'https://a.example'},
        'the value is not limited to the fields its decoder reads (1 more)',
      ),
      (
        'a reason that names no site, with a null one',
        <String, Object?>{'why': 'notAWebAddress', 'to': null},
        'the value is not limited to the fields its decoder reads (1 more)',
      ),
      (
        'a reason that names a site, with a null one',
        <String, Object?>{'why': 'tooManyRedirects', 'to': null},
        '`to` is not an origin',
      ),
    ]) {
      test('refuses $what', () {
        expect(
          () => decodeRedirectNotFollowed(JsonValue.parse(json)),
          throwsA(
            isA<FormatException>().having((e) => e.message, 'message', message),
          ),
        );
      });
    }
  });

  group('ResponseBody', () {
    for (final body in [
      const NoBody(),
      const TextBody('﻿hello'),
      BytesBody(Uint8List.fromList([0, 255, 7])),
    ]) {
      test('round-trips ${body.runtimeType}', () {
        final decoded = decodeResponseBody(
          _overTheWire(encodeResponseBody(body)),
        );
        expect(encodeResponseBody(decoded), encodeResponseBody(body));
      });
    }

    test('refuses a field its kind does not carry', () {
      expect(
        () => decodeResponseBody(
          JsonValue.parse({'kind': 'text', 'text': 'a', 'base64': ''}),
        ),
        throwsFormatException,
      );
    });

    test('refuses bytes that are not base64', () {
      expect(
        () => decodeResponseBody(
          JsonValue.parse({'kind': 'bytes', 'base64': '!!'}),
        ),
        _refusedAs('base64', 'base64'),
      );
    });
  });

  group('WebResponse', () {
    final hop = Origin.parse('https://login.example.com')!;

    test('round-trips a successful response', () {
      final decoded = decodeWebResponse(
        _overTheWire(
          encodeWebResponse(
            SuccessfulResponse(
              _successful(201),
              created: CreatedId.parse('id-1'),
              body: const TextBody('ok'),
              redirects: [hop],
            ),
          ),
        ),
      );
      expect(decoded, isA<SuccessfulResponse>());
      final successful = decoded as SuccessfulResponse; // cast-ok: just checked
      expect(successful.status.code, 201);
      expect(successful.created, CreatedId.parse('id-1'));
      expect(successful.body, isA<TextBody>());
      expect(successful.redirects, [hop]);
    });

    test('refuses an empty created id', () {
      expect(
        () => decodeWebResponse(
          JsonValue.parse({
            'outcome': 'successful',
            'status': 201,
            'created': '',
          }),
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            '`created` is not a created id',
          ),
        ),
      );
    });

    for (final notFollowed in <RedirectNotFollowed>[
      HopRefused(
        WhyHopRefused.otherOrigin,
        to: Origin.parse('https://tenant.sharepoint.example')!,
      ),
      const NoHop(WhyNoHop.notAWebAddress),
    ]) {
      test('round-trips a response with $notFollowed', () {
        final decoded = decodeWebResponse(
          _overTheWire(
            encodeWebResponse(
              RedirectNotFollowedResponse(
                _redirect(302),
                notFollowed,
                redirects: [hop],
              ),
            ),
          ),
        );
        expect(decoded.status.code, 302);
        expect(decoded.redirects, [hop]);
        expect(switch (decoded) {
          RedirectNotFollowedResponse(:final notFollowed) => notFollowed,
          SuccessfulResponse() || UnsuccessfulResponse() => null,
        }, notFollowed);
      });
    }

    test('refuses a redirect not followed with no reason', () {
      expect(
        () => decodeWebResponse(
          JsonValue.parse({'outcome': 'redirectNotFollowed', 'status': 302}),
        ),
        _refusedAs('notFollowed', 'present'),
      );
    });

    test('refuses an unknown reason', () {
      expect(
        () => decodeWebResponse(
          JsonValue.parse({
            'outcome': 'redirectNotFollowed',
            'status': 302,
            'notFollowed': {'why': 'felt like it'},
          }),
        ),
        _refusing('notFollowed.why'),
      );
    });

    test('refuses a reason whose site carries a path, without repeating '
        'the token', () {
      expect(
        () => decodeWebResponse(
          JsonValue.parse({
            'outcome': 'redirectNotFollowed',
            'status': 302,
            'notFollowed': {
              'why': 'otherOrigin',
              'to': 'https://a.example/download?sig=SECRET',
            },
          }),
        ),
        throwsA(
          isA<FormatException>()
              .having((e) => e.message, 'message', contains('notFollowed.to'))
              .having((e) => e.toString(), 'text', isNot(contains('SECRET'))),
        ),
      );
    });

    test('refuses a 3xx outcome without a 3xx status, and the reverse', () {
      expect(
        () => decodeWebResponse(
          JsonValue.parse({
            'outcome': 'redirectNotFollowed',
            'status': 404,
            'notFollowed': {'why': 'noLocation'},
          }),
        ),
        _refusing('status'),
      );
      expect(
        () => decodeWebResponse(
          JsonValue.parse({'outcome': 'unsuccessful', 'status': 302}),
        ),
        _refusing('status'),
      );
    });

    test('round-trips why a site refused', () {
      final decoded = decodeWebResponse(
        _overTheWire(
          encodeWebResponse(
            UnsuccessfulResponse(
              _unsuccessful(403),
              refusedBecause: SiteReason.parse('no'),
            ),
          ),
        ),
      );
      expect(
        (decoded as UnsuccessfulResponse).refusedBecause,
        SiteReason.parse('no'),
      ); // cast-ok: test
    });

    test('refuses a refusedBecause that is no code word', () {
      for (final text in ['', 'two words', 'x' * 49, 'f00dfeed' * 8]) {
        expect(
          () => decodeWebResponse(
            JsonValue.parse({
              'outcome': 'unsuccessful',
              'status': 403,
              'refusedBecause': text,
            }),
          ),
          _refusing('refusedBecause'),
          reason: text,
        );
      }
    });

    test('refuses a body on an unsuccessful response', () {
      expect(
        () => decodeWebResponse(
          JsonValue.parse({
            'outcome': 'unsuccessful',
            'status': 500,
            'body': {'kind': 'text', 'text': 'x'},
          }),
        ),
        _unexpectedKey,
      );
    });

    test('refuses refusedBecause on a successful response', () {
      expect(
        () => decodeWebResponse(
          JsonValue.parse({
            'outcome': 'successful',
            'status': 200,
            'refusedBecause': 'x',
          }),
        ),
        _unexpectedKey,
      );
    });

    test('refuses a status that does not match the outcome', () {
      expect(
        () => decodeWebResponse(
          JsonValue.parse({'outcome': 'successful', 'status': 500}),
        ),
        _refusing('status'),
      );
      expect(
        () => decodeWebResponse(
          JsonValue.parse({'outcome': 'unsuccessful', 'status': 204}),
        ),
        _refusing('status'),
      );
    });

    test('reads a status written as a whole double, as a web build would', () {
      expect(
        decodeWebResponse(
          JsonValue.decode('{"outcome":"unsuccessful","status":404.0}'),
        ).status.code,
        404,
      );
      expect(
        () => decodeWebResponse(
          JsonValue.decode('{"outcome":"unsuccessful","status":404.5}'),
        ),
        _refusedAs('status', 'an integer'),
      );
      expect(
        () => decodeWebResponse(
          JsonValue.decode('{"outcome":"unsuccessful","status":"404"}'),
        ),
        _refusedAs('status', 'an integer'),
      );
    });

    test('refuses a status outside 100 to 599', () {
      expect(
        () => decodeWebResponse(
          JsonValue.parse({'outcome': 'unsuccessful', 'status': -7}),
        ),
        _refusing('status'),
      );
    });

    test('refuses a 0.1 response with no outcome', () {
      expect(
        () => decodeWebResponse(JsonValue.parse({'status': 200})),
        _refusing('outcome'),
      );
    });

    test('refuses a recorded redirect that is more than a site', () {
      expect(
        () => decodeWebResponse(
          JsonValue.parse({
            'outcome': 'successful',
            'status': 200,
            'redirects': ['https://a.example/x?sig=t'],
          }),
        ),
        _refusedAs('redirects[0]', 'an origin'),
      );
    });
  });

  group('a port too large to be one is refused by its field', () {
    // Uri.tryParse accepts such a port; Uri.port then throws a
    // FormatException of its own, whose source is the port's digits.
    final digits = '9' * 20;
    final site = 'https://h.example:$digits';
    final readers = <String, (String, void Function())>{
      'a request origin': (
        'origin',
        () => decodeProposedRequest(
          _with(encodeProposedRequest(proposed), {'origin': site}),
        ),
      ),
      'a redirect rule\'s site': (
        'to[0]',
        () => decodeRedirectRule(
          JsonValue.parse({
            'rule': 'to',
            'to': [site],
          }),
        ),
      ),
      'a redirect rule\'s prefix': (
        'under.origin',
        () => decodeRedirectRule(
          JsonValue.parse({
            'rule': 'stayUnder',
            'under': {'origin': site, 'pathPrefix': '/'},
          }),
        ),
      ),
      'a recorded redirect': (
        'redirects[0]',
        () => decodeWebResponse(
          JsonValue.parse({
            'outcome': 'successful',
            'status': 200,
            'redirects': [site],
          }),
        ),
      ),
      'a hop site': (
        'to',
        () => decodeRedirectNotFollowed(
          JsonValue.parse({'why': 'otherOrigin', 'to': site}),
        ),
      ),
    };
    for (final MapEntry(key: what, value: (field, read)) in readers.entries) {
      test(what, () {
        expect(
          read,
          throwsA(
            isA<FormatException>()
                .having(
                  (e) => e.message,
                  'message',
                  startsWith('`$field` is not '),
                )
                .having((e) => e.source, 'source', isNull)
                .having((e) => e.toString(), 'text', isNot(contains(digits))),
          ),
        );
      });
    }
  });

  group('a refusal never repeats what it refused', () {
    const secret = 'SECRET';
    const signed = 'https://a.example/download?sig=$secret';
    final granted = encodeGrantedRequest(
      _keepingWholeBody(proposed, const FollowsNoRedirect())!,
    );
    // Each refused value carries the secret, as a value or as a key.
    final refusals = <String, void Function()>{
      'an unexpected key': () => decodeProposedRequest(
        _with(encodeProposedRequest(proposed), {secret: 1}),
      ),
      'a method': () => decodeMethod(JsonValue.parse(secret)),
      'a media type': () =>
          decodeContentType(JsonValue.parse('text/$secret\n')),
      'a body to keep': () => decodeBodyToKeep(JsonValue.parse(secret)),
      'a redirect rule': () =>
          decodeRedirectRule(JsonValue.parse({'rule': secret})),
      'a body kind': () =>
          decodeResponseBody(JsonValue.parse({'kind': secret})),
      'base64': () => decodeResponseBody(
        JsonValue.parse({'kind': 'bytes', 'base64': secret}),
      ),
      'a recorded redirect': () => decodeWebResponse(
        JsonValue.parse({
          'outcome': 'successful',
          'status': 200,
          'redirects': [signed],
        }),
      ),
      'an outcome': () =>
          decodeWebResponse(JsonValue.parse({'outcome': secret, 'status': 1})),
      'a reason': () =>
          decodeRedirectNotFollowed(JsonValue.parse({'why': secret})),
      "a site's reason": () => decodeWebResponse(
        JsonValue.parse({
          'outcome': 'unsuccessful',
          'status': 403,
          'refusedBecause': 'no $secret',
        }),
      ),
      'a hop site': () => decodeRedirectNotFollowed(
        JsonValue.parse({'why': 'otherOrigin', 'to': signed}),
      ),
      'a grant that does not cover': () => decodeGrantedRequest(
        _with(granted, {
          'redirects': encodeRedirectRule(
            // In the path prefix, which keeps its case; a host would be
            // lowercased and could never match the secret.
            RedirectsStayUnder(
              AddressPrefix.of(origin, PathPrefix.parse('/$secret/')!),
            ),
          ),
        }),
      ),
    };
    for (final MapEntry(key: what, value: refuse) in refusals.entries) {
      test(what, () {
        expect(
          refuse,
          throwsA(
            isA<FormatException>()
                .having((e) => e.toString(), 'text', isNot(contains(secret)))
                .having((e) => e.source, 'source', isNull),
          ),
        );
      });
    }

    // Read through is_web_address_vocabulary, whose refusals stopped
    // repeating their input in 0.1.3; this package requires 0.1.4.
    final throughAddressVocabulary = <String, void Function()>{
      'an origin': () => decodeProposedRequest(
        _with(encodeProposedRequest(proposed), {'origin': signed}),
      ),
      'a path': () => decodeProposedRequest(
        _with(encodeProposedRequest(proposed), {'path': '/x/$secret#'}),
      ),
      "a redirect rule's prefix": () => decodeRedirectRule(
        JsonValue.parse({
          'rule': 'stayUnder',
          'under': {'origin': signed, 'pathPrefix': '/'},
        }),
      ),
      "a redirect rule's unexpected key": () => decodeRedirectRule(
        JsonValue.parse({
          'rule': 'stayUnder',
          'under': {
            'origin': 'https://a.example',
            'pathPrefix': '/',
            signed: 1,
          },
        }),
      ),
    };
    test('an account', () {
      expect(
        () => decodeProposedRequest(
          _with(encodeProposedRequest(proposed), {'account': 'a b $secret'}),
        ),
        throwsA(
          isA<FormatException>()
              .having(
                (e) => e.message,
                'message',
                '`account` is not an account',
              )
              .having((e) => e.toString(), 'text', isNot(contains(secret)))
              .having((e) => e.source, 'source', isNull),
        ),
      );
    });

    for (final MapEntry(key: what, value: refuse)
        in throughAddressVocabulary.entries) {
      test('$what, read through the address vocabulary', () {
        expect(
          refuse,
          throwsA(
            isA<FormatException>()
                .having((e) => e.toString(), 'text', isNot(contains(secret)))
                .having((e) => e.source, 'source', isNull),
          ),
        );
      });
    }
  });
}
