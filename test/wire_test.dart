import 'dart:convert';
import 'dart:typed_data';

import 'package:is_sign_in_vocabulary/is_sign_in_vocabulary.dart';
import 'package:is_web_address_vocabulary/is_web_address_vocabulary.dart';
import 'package:is_web_request_vocabulary/is_web_request_vocabulary.dart';
import 'package:test/test.dart';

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

SuccessfulStatus _successful(int code) => switch (ResponseStatus.parse(code)) {
  final SuccessfulStatus s => s,
  _ => fail('$code is not successful'),
};

UnsuccessfulStatus _unsuccessful(int code) =>
    switch (ResponseStatus.parse(code)) {
      final UnsuccessfulStatus s => s,
      _ => fail('$code is not unsuccessful'),
    };

void main() {
  final origin = Origin.parse('https://api.example.com')!;
  final under = AddressPrefix.of(origin, PathPrefix.parse('/v1/')!);
  final proposed = ProposedRequest(
    origin,
    method: Method.post,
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
        _overTheWire(encodeProposedRequest(ProposedRequest(origin))),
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
        _formatNaming('request.headers'),
      );
    });

    test('refuses a proposal that claims a grant', () {
      expect(
        () => decodeProposedRequest(
          _with(encodeProposedRequest(proposed), {
            'redirects': {'rule': 'none'},
          }),
        ),
        _formatNaming('request.redirects'),
      );
    });

    test('refuses a misspelt field', () {
      expect(
        () => decodeProposedRequest(
          _with(encodeProposedRequest(proposed), {'signin': 'some-bot'}),
        ),
        _formatNaming('request.signin'),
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
  });

  group('GrantedRequest', () {
    for (final rule in [const FollowsNoRedirect(), RedirectsStayUnder(under)]) {
      test('round-trips with ${rule.runtimeType}', () {
        final granted = GrantedRequest.under(proposed, rule)!;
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
      final granted = GrantedRequest.under(
        proposed,
        const FollowsNoRedirect(),
      )!;
      expect(
        () => decodeGrantedRequest(
          _with(encodeGrantedRequest(granted), {'grantedPathPrefix': '/'}),
        ),
        _formatNaming('request.grantedPathPrefix'),
      );
    });

    test('refuses a rule that does not cover the request it grants', () {
      final granted = GrantedRequest.under(
        proposed,
        const FollowsNoRedirect(),
      )!;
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
  });

  group('RedirectRule', () {
    test('refuses an unknown rule', () {
      expect(
        () => decodeRedirectRule({'rule': 'match'}),
        _formatNaming('redirects.rule'),
      );
    });

    test('refuses "none" carrying a prefix', () {
      expect(
        () => decodeRedirectRule({
          'rule': 'none',
          'under': encodeAddressPrefix(under),
        }),
        _formatNaming('redirects.under'),
      );
    });

    test('refuses "stayUnder" with no prefix', () {
      expect(
        () => decodeRedirectRule({'rule': 'stayUnder'}),
        throwsFormatException,
      );
    });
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
    final hop = RedirectedTo.parse('https://api.example.com/v1/x')!;

    test('round-trips a successful response', () {
      final decoded = decodeWebResponse(
        _overTheWire(
          encodeWebResponse(
            SuccessfulResponse(
              _successful(201),
              created: 'id-1',
              body: const TextBody('ok'),
              redirects: [hop],
            ),
          ),
        ),
      );
      expect(decoded, isA<SuccessfulResponse>());
      final successful = decoded as SuccessfulResponse; // cast-ok: just checked
      expect(successful.status.code, 201);
      expect(successful.created, 'id-1');
      expect(successful.body, isA<TextBody>());
      expect(successful.redirects, [hop]);
    });

    test('round-trips an unfollowed redirect as unsuccessful', () {
      final decoded = decodeWebResponse(
        _overTheWire(
          encodeWebResponse(UnsuccessfulResponse(_unsuccessful(302))),
        ),
      );
      expect(decoded.status.code, 302);
      expect(decoded, isA<UnsuccessfulResponse>());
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
        _formatNaming('webResponse.body'),
      );
    });

    test('refuses refusedBecause on a successful response', () {
      expect(
        () => decodeWebResponse({
          'outcome': 'successful',
          'status': 200,
          'refusedBecause': 'x',
        }),
        _formatNaming('webResponse.refusedBecause'),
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

    test('refuses a recorded redirect that carries a query', () {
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
}
