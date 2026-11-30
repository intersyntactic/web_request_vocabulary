import 'dart:typed_data';

import 'package:is_web_address_vocabulary/is_web_address_vocabulary.dart';
import 'package:is_web_request_vocabulary/is_web_request_vocabulary.dart';
import 'package:test/test.dart';

void main() {
  final origin = Origin.parse('https://graph.example.com')!;
  final drive = AddressPrefix.of(origin, PathPrefix.parse('/v1.0/drives/d/')!);

  group('ContentType', () {
    for (final raw in [
      'application/json',
      'text/plain; charset=utf-8',
      'application/vnd.api+json',
      'multipart/form-data; boundary="a b"',
    ]) {
      test('parses $raw', () => expect(ContentType.parse(raw)?.value, raw));
    }

    for (final raw in [
      '',
      'json',
      ' application/json',
      'application/json ',
      'application/jsön',
      'application/json\r\nhost: evil.example',
      'text/plain; charset',
      'a/b/c',
    ]) {
      test('refuses ${Uri.encodeComponent(raw)}', () {
        expect(ContentType.parse(raw), isNull);
      });
    }

    test('the named types parse as themselves', () {
      for (final type in [
        ContentType.json,
        ContentType.formUrlEncoded,
        ContentType.textPlain,
      ]) {
        expect(ContentType.parse(type.value), type);
      }
    });
  });

  group('ProposedRequest', () {
    test('defaults path to WebPath.root and sends no body', () {
      final proposed = ProposedRequest(origin);
      expect(proposed.path, WebPath.root);
      expect(proposed.body, isNull);
    });
  });

  group('GrantedRequest.under', () {
    final inDrive = ProposedRequest(
      origin,
      path: WebPath.parse('/v1.0/drives/d/items/i/content')!,
    );

    test('grants with no redirect, whatever the path', () {
      final granted = GrantedRequest.under(inDrive, const FollowsNoRedirect());
      expect(granted?.proposed, same(inDrive));
      expect(granted?.redirects, const FollowsNoRedirect());
    });

    test('grants a rule that covers the request', () {
      expect(
        GrantedRequest.under(inDrive, RedirectsStayUnder(drive))?.redirects,
        RedirectsStayUnder(drive),
      );
    });

    test('is null for a rule whose path does not cover the request', () {
      final elsewhere = ProposedRequest(
        origin,
        path: WebPath.parse('/v1.0/drives/x/a')!,
      );
      expect(
        GrantedRequest.under(elsewhere, RedirectsStayUnder(drive)),
        isNull,
      );
    });

    test('is null for a rule on another origin', () {
      final other = ProposedRequest(
        Origin.parse('https://other.example.com')!,
        path: inDrive.path,
      );
      expect(GrantedRequest.under(other, RedirectsStayUnder(drive)), isNull);
    });
  });

  group('FollowsNoRedirect', () {
    test('follows nothing, even its own address, naming the site', () {
      expect(
        const FollowsNoRedirect().decide(
          Uri.parse('https://graph.example.com/v1.0/drives/d/x?t=1'),
        ),
        RedirectNotFollowed(WhyNotFollowed.noRedirectGranted, to: origin),
      );
    });
  });

  group('RedirectsStayUnder', () {
    final rule = RedirectsStayUnder(drive);
    final sharepoint = Origin.parse('https://tenant.sharepoint.example')!;

    test('follows a hop under its prefix, recorded as it was', () {
      expect(switch (rule.decide(
        Uri.parse('https://graph.example.com/v1.0/drives/d/x'),
      )) {
        FollowRedirect(:final to) => to.toString(),
        RedirectNotFollowed(:final why) => fail('not followed: $why'),
      }, 'https://graph.example.com/v1.0/drives/d/x');
    });

    const outsidePrefix = WhyNotFollowed.outsidePrefix;
    const otherOrigin = WhyNotFollowed.otherOrigin;
    const carriesToken = WhyNotFollowed.carriesQueryFragmentOrCredentials;
    for (final (what, hop, why, to) in [
      (
        'a sibling route',
        'https://graph.example.com/v1.0/drives/e/x',
        outsidePrefix,
        origin,
      ),
      (
        'the parent',
        'https://graph.example.com/v1.0/drives/',
        outsidePrefix,
        origin,
      ),
      (
        'a dot-dot escape',
        'https://graph.example.com/v1.0/drives/d/%2e%2e/e',
        outsidePrefix,
        origin,
      ),
      (
        'another origin',
        'https://tenant.sharepoint.example/v1.0/drives/d/x',
        otherOrigin,
        sharepoint,
      ),
      (
        'another port',
        'https://graph.example.com:8443/v1.0/drives/d/x',
        otherOrigin,
        Origin.parse('https://graph.example.com:8443'),
      ),
      (
        'plain http',
        'http://graph.example.com/v1.0/drives/d/x',
        otherOrigin,
        Origin.parse('http://graph.example.com'),
      ),
      (
        'a signed address on another origin',
        'https://tenant.sharepoint.example/download.aspx?tempauth=t',
        carriesToken,
        sharepoint,
      ),
      (
        'a query',
        'https://graph.example.com/v1.0/drives/d/x?tempauth=t',
        carriesToken,
        origin,
      ),
      (
        'a fragment',
        'https://graph.example.com/v1.0/drives/d/x#t',
        carriesToken,
        origin,
      ),
      (
        'credentials',
        'https://u:p@graph.example.com/v1.0/drives/d/x',
        carriesToken,
        origin,
      ),
      (
        'a relative address',
        '/v1.0/drives/d/x',
        WhyNotFollowed.notAWebAddress,
        null,
      ),
      (
        'another scheme',
        'ftp://graph.example.com/v1.0/drives/d/x',
        WhyNotFollowed.notAWebAddress,
        null,
      ),
    ]) {
      test('does not follow $what, saying why', () {
        expect(rule.decide(Uri.parse(hop)), RedirectNotFollowed(why, to: to));
      });
    }
  });

  group('RedirectedTo.parse', () {
    test('reads back an http(s) address', () {
      expect(
        RedirectedTo.parse('https://a.example/x')?.toString(),
        'https://a.example/x',
      );
    });

    for (final raw in [
      'https://a.example/x?t=1',
      'https://a.example/x#f',
      'https://u@a.example/x',
      'mailto:a@a.example',
      '/x',
    ]) {
      test('refuses $raw', () => expect(RedirectedTo.parse(raw), isNull));
    }
  });

  group('ResponseStatus.parse', () {
    test('2xx is successful', () {
      expect(ResponseStatus.parse(200), isA<SuccessfulStatus>());
      expect(ResponseStatus.parse(299), isA<SuccessfulStatus>());
    });

    test('3xx is a redirect', () {
      expect(ResponseStatus.parse(300), isA<RedirectStatus>());
      expect(ResponseStatus.parse(399), isA<RedirectStatus>());
    });

    test('1xx, 4xx and 5xx are unsuccessful', () {
      for (final code in [100, 199, 400, 404, 599]) {
        expect(ResponseStatus.parse(code), isA<UnsuccessfulStatus>());
      }
    });

    test('is null outside 100 to 599', () {
      for (final code in [-7, 0, 99, 600]) {
        expect(ResponseStatus.parse(code), isNull);
      }
    });
  });

  group('held values are copies', () {
    test("BytesBody keeps its own unmodifiable copy", () {
      final buffer = Uint8List.fromList([1, 2]);
      final body = BytesBody(buffer);
      buffer[0] = 9;
      expect(body.bytes, [1, 2]);
      expect(() => body.bytes[0] = 9, throwsUnsupportedError);
    });

    test('a response keeps its own unmodifiable redirects', () {
      final hops = [RedirectedTo.parse('https://a.example/x')!];
      final ok = switch (ResponseStatus.parse(200)) {
        final SuccessfulStatus s => s,
        _ => fail('200 is successful'),
      };
      final response = SuccessfulResponse(ok, redirects: hops);
      hops.add(RedirectedTo.parse('https://a.example/y')!);
      expect(response.redirects, hasLength(1));
      expect(() => response.redirects.add(hops.last), throwsUnsupportedError);
    });
  });
}
