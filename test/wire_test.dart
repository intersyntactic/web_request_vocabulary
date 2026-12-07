import 'dart:convert';
import 'dart:typed_data';

import 'package:is_sign_in_vocabulary/is_sign_in_vocabulary.dart';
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
Object? _overTheWire(Object? json) => jsonDecode(jsonEncode(json));

/// The encoded map of [json], with [changes] laid over it.
Map<String, Object?> _with(Object? json, Map<String, Object?> changes) => {
  ...switch (json) {
    final Map<String, Object?> map => map,
    _ => fail('not an object: $json'),
  },
  ...changes,
};

Matcher _formatNaming(String field) => throwsA(
  isA<FormatException>().having((e) => e.message, 'message', contains(field)),
);

final _unexpectedKey = throwsA(
  isA<FormatException>().having(
    (e) => e.message,
    'message',
    contains('carries a key not expected here'),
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

void main() {
  final origin = Origin.parse('https://api.example.com')!;
  final under = AddressPrefix.of(origin, PathPrefix.parse('/v1/')!);
  final proposed = ProposedRequest.change(
    origin,
    method: ChangingMethod.post,
    path: WebPath.parse('/v1/messages?x=1')!,
    signIn: SignIn.parse('some-bot'),
    body: const RequestBody('{"text":"hi"}', ContentType.json),
    keep: BodyToKeep.text,
  );

  group('Method', () {
    for (final method in Method.values) {
      test('round-trips $method', () {
        expect(decodeMethod(encodeMethod(method)), method);
      });
    }

    test('refuses an unknown method', () {
      expect(() => decodeMethod('fetch'), throwsFormatException);
    });
  });

  group('ProposedRequest', () {
    test('round-trips every field', () {
      final decoded = decodeProposedRequest(
        _overTheWire(encodeProposedRequest(proposed)),
      );
      expect(decoded.origin, proposed.origin);
      expect(decoded.method, proposed.method);
      expect(decoded.path, proposed.path);
      expect(decoded.signIn, proposed.signIn);
      expect(decoded.body?.text, proposed.body?.text);
      expect(decoded.body?.contentType, ContentType.json);
      expect(decoded.keep, proposed.keep);
    });

    test('round-trips the defaults', () {
      final decoded = decodeProposedRequest(
        _overTheWire(encodeProposedRequest(ProposedRequest.get(origin))),
      );
      expect(decoded.method, Method.get);
      expect(decoded.path, WebPath.root);
      expect(decoded.signIn, isNull);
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
          _with(encodeProposedRequest(proposed), {'signin': 'some-bot'}),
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
        _formatNaming('request.body.contentType'),
      );
    });

    test('refuses a body that is a bare string, as 0.1 wrote it', () {
      expect(
        () => decodeProposedRequest(
          _with(encodeProposedRequest(proposed), {'body': 'hi'}),
        ),
        _formatNaming('request.body'),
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
                'request.body: not carried by a GET',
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
                body: const RequestBody('x', ContentType.textPlain),
              ),
            ),
          ),
        );
        expect(decoded.method, method.method);
        expect(decoded.body?.text, 'x');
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
        expect(decoded.proposed.signIn, proposed.signIn);
      });
    }

    test('refuses a grant with no redirect rule', () {
      expect(
        () => decodeGrantedRequest(encodeProposedRequest(proposed)),
        _formatNaming('request.redirects'),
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
        _formatNaming('request.redirects'),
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
            'request.redirects: cannot be granted to this request',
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
        'with a sign-in', () {
      final granted = _keepingWholeBody(proposed, const FollowsNoRedirect())!;
      expect(proposed.signIn, isNotNull, reason: 'the fixture signs in');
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
            'request.redirects: cannot be granted to this request',
          ),
        ),
      );
    });

    test('refuses an unknown rule', () {
      expect(
        () => decodeRedirectRule({'rule': 'match'}),
        _formatNaming('redirects.rule'),
      );
    });

    for (final (rule, extra) in [
      ('none', {'under': encodeAddressPrefix(under)}),
      ('none', {'to': 'https://a.example'}),
      (
        'stayUnder',
        {'under': encodeAddressPrefix(under), 'to': 'https://a.example'},
      ),
      ('to', {'to': 'https://a.example', 'under': encodeAddressPrefix(under)}),
      ('toAnyPublicSite', {'to': 'https://a.example'}),
      ('toAnyPublicSite', {'under': encodeAddressPrefix(under)}),
    ]) {
      test('refuses "$rule" carrying ${extra.keys.join(' and ')}', () {
        expect(
          () => decodeRedirectRule({'rule': rule, ...extra}),
          _formatNaming('carries a field its rule does not'),
        );
      });
    }

    test('refuses "to" naming more than a site', () {
      expect(
        () => decodeRedirectRule({
          'rule': 'to',
          'to': ['https://a.example/x?tempauth=t'],
        }),
        _formatNaming('redirects.to[0]'),
      );
    });

    for (final (what, to, says) in [
      (
        'an http site',
        ['https://a.example', 'http://tenant.sharepoint.example'],
        'redirects.to[1]: not https',
      ),
      ('no site', <String>[], 'redirects.to: empty'),
      (
        'one site spelled two ways',
        ['https://127.0.0.1', 'https://2130706433'],
        'redirects.to: names a site twice',
      ),
      (
        'a single site not in a list',
        'https://a.example',
        'redirects.to: not a list',
      ),
    ]) {
      test('refuses "to" $what', () {
        expect(
          () => decodeRedirectRule({'rule': 'to', 'to': to}),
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
        () => decodeRedirectRule({'rule': 'stayUnder'}),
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
        'notFollowed.to: missing',
      ),
      (
        'a reason that names no site, with one',
        <String, Object?>{'why': 'noLocation', 'to': 'https://a.example'},
        'notFollowed: carries a field its reason does not',
      ),
      (
        'a reason that names no site, with a null one',
        <String, Object?>{'why': 'notAWebAddress', 'to': null},
        'notFollowed: carries a field its reason does not',
      ),
      (
        'a reason that names a site, with a null one',
        <String, Object?>{'why': 'tooManyRedirects', 'to': null},
        'notFollowed.to: not readable',
      ),
    ]) {
      test('refuses $what', () {
        expect(
          () => decodeRedirectNotFollowed(json),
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
        () => decodeResponseBody({'kind': 'text', 'text': 'a', 'base64': ''}),
        throwsFormatException,
      );
    });

    test('refuses bytes that are not base64', () {
      expect(
        () => decodeResponseBody({'kind': 'bytes', 'base64': '!!'}),
        _formatNaming('body.base64'),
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
        () => decodeWebResponse({
          'outcome': 'successful',
          'status': 201,
          'created': '',
        }),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            'webResponse.created: empty',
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
        () => decodeWebResponse({
          'outcome': 'redirectNotFollowed',
          'status': 302,
        }),
        _formatNaming('webResponse.notFollowed'),
      );
    });

    test('refuses an unknown reason', () {
      expect(
        () => decodeWebResponse({
          'outcome': 'redirectNotFollowed',
          'status': 302,
          'notFollowed': {'why': 'felt like it'},
        }),
        _formatNaming('webResponse.notFollowed.why'),
      );
    });

    test('refuses a reason whose site carries a path, without repeating '
        'the token', () {
      expect(
        () => decodeWebResponse({
          'outcome': 'redirectNotFollowed',
          'status': 302,
          'notFollowed': {
            'why': 'otherOrigin',
            'to': 'https://a.example/download?sig=SECRET',
          },
        }),
        throwsA(
          isA<FormatException>()
              .having((e) => e.message, 'message', contains('notFollowed.to'))
              .having((e) => e.toString(), 'text', isNot(contains('SECRET'))),
        ),
      );
    });

    test('refuses a 3xx outcome without a 3xx status, and the reverse', () {
      expect(
        () => decodeWebResponse({
          'outcome': 'redirectNotFollowed',
          'status': 404,
          'notFollowed': {'why': 'noLocation'},
        }),
        _formatNaming('webResponse.status'),
      );
      expect(
        () => decodeWebResponse({'outcome': 'unsuccessful', 'status': 302}),
        _formatNaming('webResponse.status'),
      );
    });

    test('round-trips why a site refused', () {
      final decoded = decodeWebResponse(
        _overTheWire(
          encodeWebResponse(
            UnsuccessfulResponse(_unsuccessful(403), refusedBecause: 'no'),
          ),
        ),
      );
      expect(
        (decoded as UnsuccessfulResponse).refusedBecause,
        'no',
      ); // cast-ok: test
    });

    test('refuses a body on an unsuccessful response', () {
      expect(
        () => decodeWebResponse({
          'outcome': 'unsuccessful',
          'status': 500,
          'body': {'kind': 'text', 'text': 'x'},
        }),
        _unexpectedKey,
      );
    });

    test('refuses refusedBecause on a successful response', () {
      expect(
        () => decodeWebResponse({
          'outcome': 'successful',
          'status': 200,
          'refusedBecause': 'x',
        }),
        _unexpectedKey,
      );
    });

    test('refuses a status that does not match the outcome', () {
      expect(
        () => decodeWebResponse({'outcome': 'successful', 'status': 500}),
        _formatNaming('webResponse.status'),
      );
      expect(
        () => decodeWebResponse({'outcome': 'unsuccessful', 'status': 204}),
        _formatNaming('webResponse.status'),
      );
    });

    test('refuses a status outside 100 to 599', () {
      expect(
        () => decodeWebResponse({'outcome': 'unsuccessful', 'status': -7}),
        _formatNaming('webResponse.status'),
      );
    });

    test('refuses a 0.1 response with no outcome', () {
      expect(
        () => decodeWebResponse({'status': 200}),
        _formatNaming('webResponse.outcome'),
      );
    });

    test('refuses a recorded redirect that is more than a site', () {
      expect(
        () => decodeWebResponse({
          'outcome': 'successful',
          'status': 200,
          'redirects': ['https://a.example/x?sig=t'],
        }),
        _formatNaming('webResponse.redirects[0]'),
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
        'request.origin',
        () => decodeProposedRequest(
          _with(encodeProposedRequest(proposed), {'origin': site}),
        ),
      ),
      'a redirect rule\'s site': (
        'redirects.to[0]',
        () => decodeRedirectRule({
          'rule': 'to',
          'to': [site],
        }),
      ),
      'a redirect rule\'s prefix': (
        'redirects.under',
        () => decodeRedirectRule({
          'rule': 'stayUnder',
          'under': {'origin': site, 'pathPrefix': '/'},
        }),
      ),
      'a recorded redirect': (
        'webResponse.redirects[0]',
        () => decodeWebResponse({
          'outcome': 'successful',
          'status': 200,
          'redirects': [site],
        }),
      ),
      'a hop site': (
        'notFollowed.to',
        () => decodeRedirectNotFollowed({'why': 'otherOrigin', 'to': site}),
      ),
    };
    for (final MapEntry(key: what, value: (field, read)) in readers.entries) {
      test(what, () {
        expect(
          read,
          throwsA(
            isA<FormatException>()
                .having((e) => e.message, 'message', startsWith('$field: '))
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
      'a method': () => decodeMethod(secret),
      'a media type': () => decodeContentType('text/$secret\n'),
      'a body to keep': () => decodeBodyToKeep(secret),
      'a redirect rule': () => decodeRedirectRule({'rule': secret}),
      'a body kind': () => decodeResponseBody({'kind': secret}),
      'base64': () => decodeResponseBody({'kind': 'bytes', 'base64': secret}),
      'a recorded redirect': () => decodeWebResponse({
        'outcome': 'successful',
        'status': 200,
        'redirects': [signed],
      }),
      'an outcome': () => decodeWebResponse({'outcome': secret, 'status': 1}),
      'a reason': () => decodeRedirectNotFollowed({'why': secret}),
      'a hop site': () =>
          decodeRedirectNotFollowed({'why': 'otherOrigin', 'to': signed}),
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
      "a redirect rule's prefix": () => decodeRedirectRule({
        'rule': 'stayUnder',
        'under': {'origin': signed, 'pathPrefix': '/'},
      }),
      "a redirect rule's unexpected key": () => decodeRedirectRule({
        'rule': 'stayUnder',
        'under': {'origin': 'https://a.example', 'pathPrefix': '/', signed: 1},
      }),
    };
    // Parsed with SignIn.parse, not decodeSignIn, whose refusal repeats its
    // input (https://github.com/intersyntactic/sign_in_vocabulary/issues/6).
    test('a sign-in', () {
      expect(
        () => decodeProposedRequest(
          _with(encodeProposedRequest(proposed), {'signIn': 'a b $secret'}),
        ),
        throwsA(
          isA<FormatException>()
              .having(
                (e) => e.message,
                'message',
                'request.signIn: not a sign-in',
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
