import 'dart:convert';
import 'dart:typed_data';

import 'package:is_sign_in_vocabulary/is_sign_in_vocabulary.dart';
import 'package:is_web_address_vocabulary/is_web_address_vocabulary.dart';
import 'package:is_web_request_vocabulary/is_web_request_vocabulary.dart';
import 'package:test/test.dart';

void main() {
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

  group('headers', () {
    test('round-trips', () {
      final headers = {'content-type': 'application/json'};
      expect(decodeHeaders(encodeHeaders(headers)), headers);
    });

    test('refuses a credential header', () {
      expect(
        () => decodeHeaders({'authorization': 'secret'}),
        throwsFormatException,
      );
    });

    test('refuses two names the same ignoring case, naming the field', () {
      expect(
        () => decodeHeaders({
          'content-type': 'application/json',
          'Content-Type': 'application/x-www-form-urlencoded',
        }),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('headers.Content-Type'),
          ),
        ),
      );
    });

    test('a proposal read back with such headers is refused', () {
      final origin = Origin.parse('https://api.example.com')!;
      final json = encodeProposedRequest(ProposedRequest(origin));
      final withRepeat = {
        ...json!
            as Map<
              String,
              Object?
            >, // cast-ok: encodeProposedRequest returns a map
        'headers': {'accept': 'a', 'Accept': 'b'},
      };
      expect(() => decodeProposedRequest(withRepeat), throwsFormatException);
    });
  });

  group('ProposedRequest and GrantedRequest', () {
    final origin = Origin.parse('https://api.example.com')!;

    test('round-trips with defaults', () {
      final request = ProposedRequest(origin);
      final decoded = decodeProposedRequest(encodeProposedRequest(request));
      expect(decoded.origin, origin);
      expect(decoded.method, Method.get);
      expect(decoded.path, WebPath.root);
      expect(decoded.signIn, isNull);
      expect(decoded.headers, isEmpty);
      expect(decoded.body, isNull);
    });

    test('round-trips every field set', () {
      final request = ProposedRequest(
        origin,
        method: Method.post,
        path: WebPath.parse('/v3/send')!,
        signIn: SignIn.parse('some-bot'),
        headers: const {'content-type': 'application/json'},
        body: '{}',
      );
      final decoded = decodeProposedRequest(encodeProposedRequest(request));
      expect(decoded.origin, request.origin);
      expect(decoded.method, request.method);
      expect(decoded.path, request.path);
      expect(decoded.signIn, request.signIn);
      expect(decoded.headers, request.headers);
      expect(decoded.body, request.body);
      expect(decoded.keep, BodyToKeep.none);
    });

    test('round-trips what to keep of the body', () {
      for (final keep in BodyToKeep.values) {
        final decoded = decodeProposedRequest(
          encodeProposedRequest(ProposedRequest(origin, keep: keep)),
        );
        expect(decoded.keep, keep);
      }
    });

    test('writes no keep when it keeps nothing, as before', () {
      expect(
        encodeProposedRequest(ProposedRequest(origin)),
        isNot(contains('keep')),
      );
    });

    test('a proposal that claims a grant is refused, naming the key', () {
      expect(
        () => decodeProposedRequest({
          'origin': 'https://api.example.com',
          'path': '/v1.0/drives/d/x',
          'grantedPathPrefix': '/v1.0/drives/d/',
        }),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('request.grantedPathPrefix: a proposal carries no grant'),
          ),
        ),
      );
    });

    test('a granted request round-trips with its prefix', () {
      final granted = GrantedRequest.under(
        ProposedRequest(
          origin,
          method: Method.post,
          path: WebPath.parse('/v1.0/drives/d/items/i/content')!,
          signIn: SignIn.parse('some-bot'),
          body: '{}',
          keep: BodyToKeep.bytes,
        ),
        PathPrefix.parse('/v1.0/drives/d/')!,
      );
      final json = jsonDecode(jsonEncode(encodeGrantedRequest(granted)));
      expect(json, containsPair('grantedPathPrefix', '/v1.0/drives/d/'));
      final decoded = decodeGrantedRequest(json);
      expect(decoded.grantedPathPrefix, granted.grantedPathPrefix);
      expect(decoded.proposed.path, granted.proposed.path);
      expect(decoded.proposed.method, Method.post);
      expect(decoded.proposed.signIn, granted.proposed.signIn);
      expect(decoded.proposed.body, '{}');
      expect(decoded.proposed.keep, BodyToKeep.bytes);
    });

    test('a granted request needs a prefix that covers its path', () {
      Matcher naming(String text) => throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains(text),
        ),
      );
      expect(
        () => decodeGrantedRequest({'origin': 'https://api.example.com'}),
        naming('request.grantedPathPrefix: missing'),
      );
      expect(
        () => decodeGrantedRequest({
          'origin': 'https://api.example.com',
          'path': '/v1.0/drives/other/x',
          'grantedPathPrefix': '/v1.0/drives/d/',
        }),
        naming('request.path: not under request.grantedPathPrefix'),
      );
      expect(
        () => decodeGrantedRequest({
          'origin': 'https://api.example.com',
          'grantedPathPrefix': '/no-slash',
        }),
        throwsFormatException,
      );
    });

    test('refuses a credential header, naming the field', () {
      expect(
        () => decodeProposedRequest({
          'origin': 'https://api.example.com',
          'headers': {'authorization': 'secret'},
        }),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('request.headers'),
          ),
        ),
      );
    });
  });

  group('WebResponse', () {
    test('round-trips a success', () {
      final response = const WebResponse(status: 201, created: 'abc123');
      final decoded = decodeWebResponse(encodeWebResponse(response));
      expect(decoded.status, 201);
      expect(decoded.created, 'abc123');
      expect(decoded.refusedBecause, isNull);
    });

    test('round-trips a failure', () {
      final response = const WebResponse(
        status: 400,
        refusedBecause: 'bad request',
      );
      final decoded = decodeWebResponse(encodeWebResponse(response));
      expect(decoded.status, 400);
      expect(decoded.created, isNull);
      expect(decoded.refusedBecause, 'bad request');
    });

    test('writes no body or redirect when it has none, as before', () {
      expect(encodeWebResponse(const WebResponse(status: 200)), {
        'status': 200,
        'created': null,
        'refusedBecause': null,
      });
      expect(decodeWebResponse({'status': 200}).body, isA<NoBody>());
    });

    test('round-trips a text body', () {
      final decoded = decodeWebResponse(
        encodeWebResponse(
          const WebResponse(status: 200, body: TextBody('{"value":[]}')),
        ),
      );
      expect((decoded.body as TextBody).text, '{"value":[]}');
    });

    test('round-trips a bytes body that is not UTF-8', () {
      final bytes = Uint8List.fromList([0x50, 0x4b, 0x03, 0x04, 0xff, 0x00]);
      final decoded = decodeWebResponse(
        encodeWebResponse(WebResponse(status: 200, body: BytesBody(bytes))),
      );
      expect((decoded.body as BytesBody).bytes, bytes);
    });

    test('round-trips every followed redirect, in order', () {
      final hops = [
        RedirectedTo.of(Uri.parse('https://tenant.sharepoint.com/download'))!,
        RedirectedTo.of(Uri.parse('https://cdn.example.net/blob'))!,
      ];
      final decoded = decodeWebResponse(
        encodeWebResponse(WebResponse(status: 200, redirects: hops)),
      );
      expect(decoded.redirects, hops);
    });

    test('reads no redirects as none', () {
      expect(decodeWebResponse({'status': 200}).redirects, isEmpty);
    });

    test('refuses a recorded redirect that carries a query, naming it', () {
      expect(
        () => decodeWebResponse({
          'status': 200,
          'redirects': [
            'https://tenant.sharepoint.com/download',
            'https://cdn.example.net/blob?tempauth=secret',
          ],
        }),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('webResponse.redirects[1]'),
          ),
        ),
      );
    });
  });

  group('RedirectedTo', () {
    test('drops the query, fragment and credentials', () {
      final to = RedirectedTo.of(
        Uri.parse('https://u:p@tenant.sharepoint.com/d.aspx?tempauth=x#f'),
      )!;
      expect(to.toString(), 'https://tenant.sharepoint.com/d.aspx');
    });

    test('is null for an address that is not http(s)', () {
      expect(RedirectedTo.of(Uri.parse('ftp://example.com/f')), isNull);
    });
  });
}
