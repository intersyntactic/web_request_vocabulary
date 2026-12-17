import 'dart:convert';
import 'dart:typed_data';

import 'package:checked_json/checked_json.dart';
import 'package:is_account_vocabulary/is_account_vocabulary.dart';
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

void main() {
  final origin = Origin.parse('https://graph.example.com')!;
  final drive = AddressPrefix.of(origin, PathPrefix.parse('/v1.0/drives/d/')!);

  /// [rule]'s decision on [hop] for a request it grants, in [drive], sent
  /// with [method].
  RedirectDecision decide(
    RedirectRule rule,
    Uri hop, {
    Method method = Method.get,
    int alreadyFollowed = 0,
  }) {
    final path = WebPath.parse('/v1.0/drives/d/x')!;
    final proposed = switch (method.changing) {
      null => ProposedRequest.get(origin, path: path),
      final changing => ProposedRequest.change(
        origin,
        method: changing,
        path: path,
      ),
    };
    return _keepingWholeBody(
      proposed,
      rule,
    )!.decide(hop, alreadyFollowed: alreadyFollowed);
  }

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

  group('RequestBody.of', () {
    for (final (what, text) in [
      ('a lone high surrogate', 'a\uD800'),
      ('a lone low surrogate', '\uDC00a'),
      ('U+FFFE', 'a\uFFFE'),
      ('U+FDD0', '\uFDD0'),
      ('a noncharacter above the first plane', '\u{1FFFF}'),
      ('JSON text jsonEncode left U+FFFE in', jsonEncode('a\uFFFE')),
    ]) {
      test('refuses $what', () {
        expect(RequestBody.of(text, ContentType.textPlain), isNull);
      });
    }

    for (final (what, text) in [
      ('no text', ''),
      ('a whole surrogate pair', '\u{1F600}'),
      ('the replacement character', '\uFFFD'),
      ('a lone surrogate jsonEncode escaped', jsonEncode('a\uD800')),
    ]) {
      test('keeps $what, which is then written and read back as JSON', () {
        final body = RequestBody.of(text, ContentType.textPlain)!;
        final read = decodeRequestBody(
          JsonValue.decode(jsonEncode(encodeRequestBody(body))),
        );
        expect(read.text, text);
        expect(read.contentType, ContentType.textPlain);
      });
    }
  });

  group('ProposedRequest', () {
    test('defaults path to WebPath.root and sends no body', () {
      final proposed = ProposedRequest.get(origin);
      expect(proposed.path, WebPath.root);
      expect(proposed.body, isNull);
    });
  });

  group('GrantedRequest.under', () {
    final inDrive = ProposedRequest.get(
      origin,
      path: WebPath.parse('/v1.0/drives/d/items/i/content')!,
    );

    test('grants with no redirect, whatever the path', () {
      final granted = _keepingWholeBody(inDrive, const FollowsNoRedirect());
      expect(granted?.proposed, same(inDrive));
      expect(granted?.redirects, const FollowsNoRedirect());
    });

    test('grants a rule that covers the request', () {
      expect(
        _keepingWholeBody(inDrive, RedirectsStayUnder(drive))?.redirects,
        RedirectsStayUnder(drive),
      );
    });

    test('is null for a rule whose path does not cover the request', () {
      final elsewhere = ProposedRequest.get(
        origin,
        path: WebPath.parse('/v1.0/drives/x/a')!,
      );
      expect(_keepingWholeBody(elsewhere, RedirectsStayUnder(drive)), isNull);
    });

    test('is null for a rule on another origin', () {
      final other = ProposedRequest.get(
        Origin.parse('https://other.example.com')!,
        path: inDrive.path,
      );
      expect(_keepingWholeBody(other, RedirectsStayUnder(drive)), isNull);
    });
  });

  group('FollowsNoRedirect', () {
    test('follows nothing, even its own address, naming the site', () {
      expect(
        decide(
          const FollowsNoRedirect(),
          Uri.parse('https://graph.example.com/v1.0/drives/d/x?t=1'),
          method: Method.get,
          alreadyFollowed: 0,
        ),
        HopRefused(WhyHopRefused.noRedirectGranted, to: origin),
      );
    });
  });

  group('RedirectsStayUnder', () {
    final rule = RedirectsStayUnder(drive);
    final sharepoint = Origin.parse('https://tenant.sharepoint.example')!;

    test('follows a hop under its prefix with the account, recorded as it '
        'was', () {
      const address = 'https://graph.example.com/v1.0/drives/d/x';
      final follow = switch (decide(
        rule,
        Uri.parse(address),
        method: Method.get,
        alreadyFollowed: 2,
      )) {
        final FollowRedirect follow => follow,
        final RedirectNotFollowed notFollowed => fail('$notFollowed'),
      };
      expect(follow.fetch.uri.toString(), address);
      expect(follow.fetch.site, origin);
      expect(follow.goesAsAccount, isTrue);
    });

    const outsidePrefix = WhyHopRefused.outsidePrefix;
    const otherOrigin = WhyHopRefused.otherOrigin;
    const carriesToken = WhyHopRefused.carriesQueryFragmentOrCredentials;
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
        Origin.parse('https://graph.example.com:8443')!,
      ),
      (
        'plain http',
        'http://graph.example.com/v1.0/drives/d/x',
        otherOrigin,
        Origin.parse('http://graph.example.com')!,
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
    ]) {
      test('does not follow $what, saying why and naming its site', () {
        expect(
          decide(rule, Uri.parse(hop), method: Method.get, alreadyFollowed: 0),
          HopRefused(why, to: to),
        );
      });
    }

    for (final (what, hop) in [
      ('a relative address', '/v1.0/drives/d/x'),
      ('another scheme', 'ftp://graph.example.com/v1.0/drives/d/x'),
    ]) {
      test('does not follow $what, naming no site', () {
        expect(
          decide(rule, Uri.parse(hop), method: Method.get, alreadyFollowed: 0),
          const NoHop(WhyNoHop.notAWebAddress),
        );
      });
    }
  });

  group('RedirectsTo', () {
    // The measured shape of Graph's /content redirect (issue 10).
    final sharepoint = Origin.parse('https://tenant.sharepoint.example')!;
    final rule = _redirectsTo([sharepoint])!;
    const signed =
        'https://tenant.sharepoint.example/sites/team/_layouts/15/download.aspx'
        '?UniqueId=u&Translate=false&tempauth=SECRET&ApiVersion=2.0';

    test('follows the first hop to its site, query and all, with no '
        'account, recorded as the bare site', () {
      final follow = switch (decide(
        rule,
        Uri.parse(signed),
        method: Method.get,
        alreadyFollowed: 0,
      )) {
        final FollowRedirect follow => follow,
        final RedirectNotFollowed notFollowed => fail('$notFollowed'),
      };
      expect(follow.fetch.uri.toString(), signed);
      expect(
        'fetching ${follow.fetch} failed',
        'fetching https://tenant.sharepoint.example failed',
        reason: 'written into a log or an error, the hop shows no token',
      );
      expect(follow.goesAsAccount, isFalse);
      expect(follow.fetch.site, sharepoint);
    });

    for (final (what, hop, alreadyFollowed, why, to) in [
      (
        'a second hop, even to its site',
        signed,
        1,
        WhyHopRefused.tooManyRedirects,
        sharepoint,
      ),
      (
        'a OneDrive site when it names the team site',
        'https://tenant-my.sharepoint.example/personal/p/x?tempauth=t',
        0,
        WhyHopRefused.otherOrigin,
        Origin.parse('https://tenant-my.sharepoint.example')!,
      ),
      (
        'plain http to its host',
        'http://tenant.sharepoint.example/x?tempauth=t',
        0,
        WhyHopRefused.otherOrigin,
        Origin.parse('http://tenant.sharepoint.example')!,
      ),
      (
        'credentials',
        'https://u:p@tenant.sharepoint.example/x?tempauth=t',
        0,
        WhyHopRefused.carriesQueryFragmentOrCredentials,
        sharepoint,
      ),
      (
        'a fragment',
        'https://tenant.sharepoint.example/x?tempauth=t#f',
        0,
        WhyHopRefused.carriesQueryFragmentOrCredentials,
        sharepoint,
      ),
    ]) {
      test('does not follow $what, saying why and naming its site', () {
        expect(
          decide(
            rule,
            Uri.parse(hop),
            method: Method.get,
            alreadyFollowed: alreadyFollowed,
          ),
          HopRefused(why, to: to),
        );
      });
    }

    for (final (what, hop) in [
      ('a relative address', '/x?tempauth=t'),
      (
        'its host with a trailing dot, a second spelling of the same machine',
        'https://tenant.sharepoint.example./x?tempauth=t',
      ),
    ]) {
      test('does not follow $what, naming no site', () {
        expect(
          decide(rule, Uri.parse(hop), method: Method.get, alreadyFollowed: 0),
          const NoHop(WhyNoHop.notAWebAddress),
        );
      });
    }

    test('follows a hop that spells its site another way, fetching it at '
        'the host it was judged as', () {
      final loopback = _redirectsTo([Origin.parse('https://127.0.0.1')!])!;
      final follow = decide(
        loopback,
        Uri.parse('https://2130706433/x?tempauth=t'),
        method: Method.get,
        alreadyFollowed: 0,
      );
      expect(
        follow,
        isA<FollowRedirect>().having(
          (f) => f.fetch.uri.toString(),
          'fetch.uri',
          'https://127.0.0.1/x?tempauth=t',
        ),
      );
    });

    test('is not granted to the request\'s own origin', () {
      expect(
        _keepingWholeBody(
          ProposedRequest.get(sharepoint),
          _redirectsTo([sharepoint])!,
        ),
        isNull,
      );
    });

    test('is granted from another origin', () {
      expect(
        _keepingWholeBody(ProposedRequest.get(origin), rule)?.redirects,
        rule,
      );
    });

    test('is granted to a plain http request on a site it names as https', () {
      expect(
        _keepingWholeBody(
          ProposedRequest.get(
            Origin.parse('http://tenant.sharepoint.example')!,
          ),
          rule,
        )?.redirects,
        rule,
        reason: 'http://tenant.sharepoint.example is another origin',
      );
    });

    test('names at least one site', () {
      expect(RedirectsTo.of(const []), isNull);
    });

    group('to several sites', () {
      final oneDrive = Origin.parse('https://tenant-my.sharepoint.example')!;
      final both = _redirectsTo([sharepoint, oneDrive])!;

      for (final (what, hop, site) in [
        ('the team site', signed, sharepoint),
        (
          'the OneDrive',
          'https://tenant-my.sharepoint.example/personal/p/x?tempauth=t',
          oneDrive,
        ),
      ]) {
        test('follows the first hop to $what, with no account', () {
          final follow = decide(
            both,
            Uri.parse(hop),
            method: Method.get,
            alreadyFollowed: 0,
          );
          expect(
            follow,
            isA<FollowRedirect>()
                .having((f) => f.fetch.site, 'fetch.site', site)
                .having((f) => f.goesAsAccount, 'goesAsAccount', isFalse),
          );
        });
      }

      test('does not follow a site outside the set', () {
        expect(
          decide(
            both,
            Uri.parse('https://evil.example/x?tempauth=t'),
            method: Method.get,
            alreadyFollowed: 0,
          ),
          HopRefused(
            WhyHopRefused.otherOrigin,
            to: Origin.parse('https://evil.example')!,
          ),
        );
      });

      test('does not follow a second hop, even into the set', () {
        expect(
          decide(
            both,
            Uri.parse(signed),
            method: Method.get,
            alreadyFollowed: 1,
          ),
          HopRefused(WhyHopRefused.tooManyRedirects, to: sharepoint),
        );
      });

      test('holds two spellings of one site as one member', () {
        final spelledTwice = _redirectsTo([
          Origin.parse('https://127.0.0.1')!,
          Origin.parse('https://2130706433')!,
        ])!;
        expect(spelledTwice.sites, hasLength(1));
        expect(spelledTwice, _redirectsTo([Origin.parse('https://127.1')!]));
      });

      test('equals the same sites in any order', () {
        final reversed = _redirectsTo([oneDrive, sharepoint])!;
        expect(reversed, both);
        expect(reversed.hashCode, both.hashCode);
        expect(both, isNot(_redirectsTo([sharepoint])));
      });

      test('is not granted when the request\'s own origin is in the set', () {
        expect(_keepingWholeBody(ProposedRequest.get(oneDrive), both), isNull);
      });

      test('cannot be changed through its sites', () {
        expect(
          () => both.sites.add(HttpsOrigin.of(origin)!),
          throwsUnsupportedError,
        );
      });
    });
  });

  group('a followed hop is fetched at the host it was judged as', () {
    for (final (rule, site, hop, fetched) in [
      (
        RedirectsStayUnder(
          AddressPrefix.of(
            Origin.parse('https://127.0.0.1')!,
            PathPrefix.parse('/d/')!,
          ),
        ),
        'https://127.0.0.1',
        'https://127.1/d/x',
        'https://127.0.0.1/d/x',
      ),
      (
        RedirectsStayUnder(
          AddressPrefix.of(
            Origin.parse('https://[::1]')!,
            PathPrefix.parse('/d/')!,
          ),
        ),
        'https://[::1]',
        'https://[0:0::1]/d/x',
        'https://[::1]/d/x',
      ),
      (
        const RedirectsToAnyPublicSite(),
        'https://graph.example.com',
        'https://0x7f.1/x?q=1',
        'https://127.0.0.1/x?q=1',
      ),
    ]) {
      test('${rule.runtimeType}: $hop is fetched as $fetched', () {
        final from = Origin.parse(site)!;
        final granted = _keepingWholeBody(
          ProposedRequest.get(from, path: WebPath.parse('/d/x')!),
          rule,
        )!;
        expect(
          granted.decide(Uri.parse(hop), alreadyFollowed: 0),
          isA<FollowRedirect>().having(
            (f) => f.fetch.uri.toString(),
            'fetch.uri',
            fetched,
          ),
        );
      });
    }
  });

  group('RedirectsToAnyPublicSite', () {
    const rule = RedirectsToAnyPublicSite();

    for (final hop in [
      'https://graph.example.com/v1.0/drives/d/x',
      'https://www.example.org/',
      'http://short.example/abc',
      'https://cdn.example.net/file?sig=SECRET',
    ]) {
      test('follows $hop with no account, recorded as its site', () {
        final follow = switch (decide(rule, Uri.parse(hop))) {
          final FollowRedirect follow => follow,
          final RedirectNotFollowed notFollowed => fail('$notFollowed'),
        };
        expect(follow.fetch.uri.toString(), hop);
        expect(follow.goesAsAccount, isFalse);
        expect('${follow.fetch}', isNot(contains('SECRET')));
      });
    }

    for (final hop in [
      'https://u:p@www.example.org/',
      'https://www.example.org/#f',
    ]) {
      test('does not follow $hop', () {
        expect(
          decide(rule, Uri.parse(hop)),
          HopRefused(
            WhyHopRefused.carriesQueryFragmentOrCredentials,
            to: Origin.parse('https://www.example.org')!,
          ),
        );
      });
    }

    test('stops at its own count', () {
      final hop = Uri.parse('https://www.example.org/');
      expect(
        decide(
          rule,
          hop,
          alreadyFollowed: RedirectsToAnyPublicSite.mostFollowed - 1,
        ),
        isA<FollowRedirect>(),
      );
      expect(
        decide(
          rule,
          hop,
          alreadyFollowed: RedirectsToAnyPublicSite.mostFollowed,
        ),
        isA<HopRefused>().having(
          (n) => n.why,
          'why',
          WhyHopRefused.tooManyRedirects,
        ),
      );
    });

    test('is never granted to a request with an account', () {
      expect(
        _keepingWholeBody(
          ProposedRequest.get(origin, account: Account.parse('graph')),
          rule,
        ),
        isNull,
      );
    });

    test('is granted to a request with no account', () {
      expect(
        _keepingWholeBody(ProposedRequest.get(origin), rule)?.redirects,
        rule,
      );
    });
  });

  group('isNotPublicAddress', () {
    List<int> v4(String dotted) => [
      for (final part in dotted.split('.')) int.parse(part),
    ];

    /// [dotted] as the 6to4 prefix that carries it: 2002:AABB:CCDD::.
    String sixToFour(String dotted) {
      final hex = [
        for (final b in v4(dotted)) b.toRadixString(16).padLeft(2, '0'),
      ];
      return '2002:${hex[0]}${hex[1]}:${hex[2]}${hex[3]}::1';
    }

    for (final address in [
      '0.0.0.0',
      '0.255.255.255',
      '10.0.0.0',
      '10.255.255.255',
      '100.64.0.0',
      '100.127.255.255',
      '127.0.0.1',
      '127.255.255.255',
      '169.254.0.0',
      '169.254.169.254',
      '172.16.0.0',
      '172.31.255.255',
      '192.168.0.0',
      '192.168.255.255',
      '192.0.0.0',
      '192.0.0.255',
      '192.0.2.0',
      '192.0.2.255',
      '192.88.99.0',
      '192.88.99.255',
      '198.18.0.0',
      '198.19.255.255',
      '198.51.100.0',
      '198.51.100.255',
      '203.0.113.0',
      '203.0.113.255',
      '224.0.0.0',
      '239.255.255.255',
      '240.0.0.0',
      '255.255.255.255',
    ]) {
      test('refuses $address', () {
        expect(isNotPublicAddress(v4(address)), isTrue);
        expect(
          isNotPublicAddress(Uri.parseIPv6Address('::ffff:$address')),
          isTrue,
          reason: 'written inside IPv6',
        );
        expect(
          isNotPublicAddress(Uri.parseIPv6Address('64:ff9b::$address')),
          isTrue,
          reason: 'through well-known NAT64',
        );
        expect(
          isNotPublicAddress(Uri.parseIPv6Address(sixToFour(address))),
          isTrue,
          reason: 'inside 6to4',
        );
      });
    }

    for (final address in [
      '1.0.0.0',
      '9.255.255.255',
      '11.0.0.0',
      '100.63.255.255',
      '100.128.0.0',
      '126.255.255.255',
      '128.0.0.0',
      '169.253.255.255',
      '169.255.0.0',
      '172.15.255.255',
      '172.32.0.0',
      '192.167.255.255',
      '192.169.0.0',
      '8.8.8.8',
      '191.255.255.255',
      '192.0.1.0',
      '192.0.3.0',
      '192.1.0.0',
      '192.88.98.255',
      '192.88.100.0',
      '198.17.255.255',
      '198.20.0.0',
      '198.51.99.255',
      '198.51.101.0',
      '203.0.112.255',
      '203.0.114.0',
      '223.255.255.255',
    ]) {
      test('allows $address', () {
        expect(isNotPublicAddress(v4(address)), isFalse);
        expect(
          isNotPublicAddress(Uri.parseIPv6Address('::ffff:$address')),
          isFalse,
          reason: 'written inside IPv6',
        );
        expect(
          isNotPublicAddress(Uri.parseIPv6Address('64:ff9b::$address')),
          isFalse,
          reason: 'through well-known NAT64',
        );
        expect(
          isNotPublicAddress(Uri.parseIPv6Address(sixToFour(address))),
          isFalse,
          reason: 'inside 6to4',
        );
      });
    }

    for (final address in [
      '::',
      '::1',
      'fe80::',
      'febf:ffff:ffff:ffff:ffff:ffff:ffff:ffff',
      'fc00::',
      'fdff:ffff:ffff:ffff:ffff:ffff:ffff:ffff',
      'fec0::',
      'feff:ffff:ffff:ffff:ffff:ffff:ffff:ffff',
      '64:ff9b:1::',
      '64:ff9b:1:ffff:ffff:ffff:ffff:ffff',
      // Outside global unicast, whatever it is.
      '::2',
      '::10.0.0.1',
      '::127.0.0.1',
      '::8.8.8.8',
      '::fffe:a00:1',
      '64:ff9b:2::',
      '64:ff9b:0:1::a00:1',
      '64:ff9a::a00:1',
      '100::',
      '1fff:ffff:ffff:ffff:ffff:ffff:ffff:ffff',
      '4000::',
      'fbff:ffff:ffff:ffff:ffff:ffff:ffff:ffff',
      'fe00::',
      'fe7f:ffff:ffff:ffff:ffff:ffff:ffff:ffff',
      'ff02::1',
      'ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff',
      // Inside it, but not public.
      '2001::',
      '2001:0:4136:e378:8000:63bf:3fff:fdd2',
      '2001:1ff:ffff:ffff:ffff:ffff:ffff:ffff',
      '2001:db8::',
      '2001:db8:ffff:ffff:ffff:ffff:ffff:ffff',
      '3fff::',
      '3fff:fff:ffff:ffff:ffff:ffff:ffff:ffff',
    ]) {
      test('refuses $address', () {
        expect(isNotPublicAddress(Uri.parseIPv6Address(address)), isTrue);
      });
    }

    for (final address in [
      '2000::',
      '2001:200::',
      '2001:4860:4860::8888',
      '2001:db7:ffff:ffff:ffff:ffff:ffff:ffff',
      '2001:db9::',
      '2002:808:808::1',
      '2600::',
      '3ffe:ffff:ffff:ffff:ffff:ffff:ffff:ffff',
      '3fff:1000::',
    ]) {
      test('allows $address', () {
        expect(isNotPublicAddress(Uri.parseIPv6Address(address)), isFalse);
      });
    }

    test('refuses an address of any other length', () {
      expect(isNotPublicAddress(const []), isTrue);
      expect(isNotPublicAddress(const [8, 8, 8]), isTrue);
    });
  });

  group('every rule', () {
    final sharepoint = Origin.parse('https://tenant.sharepoint.example')!;
    final rules = <(RedirectRule, String)>[
      (RedirectsStayUnder(drive), 'https://graph.example.com/v1.0/drives/d/x'),
      (
        _redirectsTo([sharepoint])!,
        'https://tenant.sharepoint.example/x?tempauth=t',
      ),
      (const RedirectsToAnyPublicSite(), 'https://www.example.org/x?q=1'),
    ];

    for (final rule in [
      const FollowsNoRedirect(),
      for (final (r, _) in rules) r,
    ]) {
      test('${rule.runtimeType} answers, not throws, for a port too large to '
          'be one', () {
        expect(
          decide(
            rule,
            Uri.parse('https://a.example:${'9' * 20}/x?t=1'),
            method: Method.get,
            alreadyFollowed: 0,
          ),
          const NoHop(WhyNoHop.notAWebAddress),
        );
      });
    }

    for (final (rule, hop) in rules) {
      for (final method in Method.values.where((m) => m != Method.get)) {
        test('${rule.runtimeType} follows no ${method.name}, since its body '
            'would be sent again', () {
          expect(
            decide(rule, Uri.parse(hop), method: method, alreadyFollowed: 0),
            isA<HopRefused>().having(
              (n) => n.why,
              'why',
              WhyHopRefused.notAGet,
            ),
          );
        });
      }

      test('${rule.runtimeType} refuses a negative count', () {
        expect(
          decide(rule, Uri.parse(hop), method: Method.get, alreadyFollowed: -1),
          isA<HopRefused>().having(
            (n) => n.why,
            'why',
            WhyHopRefused.tooManyRedirects,
          ),
        );
      });
    }

    test('RedirectsStayUnder stops at its own count', () {
      final rule = RedirectsStayUnder(drive);
      final hop = Uri.parse('https://graph.example.com/v1.0/drives/d/x');
      expect(
        decide(
          rule,
          hop,
          method: Method.get,
          alreadyFollowed: RedirectsStayUnder.mostFollowed - 1,
        ),
        isA<FollowRedirect>(),
      );
      expect(
        decide(
          rule,
          hop,
          method: Method.get,
          alreadyFollowed: RedirectsStayUnder.mostFollowed,
        ),
        HopRefused(WhyHopRefused.tooManyRedirects, to: origin),
      );
    });

    for (final hop in [
      'https://graph.example.com/v1.0/drives/d/%2e%2e%2fsecret',
      'https://graph.example.com/v1.0/drives/d/%2E%2E%5Csecret',
    ]) {
      test('an escaped dot-dot is not checkable, so not followed: $hop', () {
        expect(
          decide(RedirectsStayUnder(drive), Uri.parse(hop)),
          HopRefused(WhyHopRefused.pathNotCheckable, to: origin),
        );
      });
    }
  });

  group('a followed hop is recorded as its site only', () {
    // An encoded ? or # leaves Uri.hasQuery and hasFragment false, so the
    // token sits in the path; only the site is ever recorded.
    for (final path in [
      '/v1.0/drives/d/item%3Ftempauth=SECRET',
      '/v1.0/drives/d/item%3ftempauth=SECRET',
      '/v1.0/drives/d/item%23SECRET',
    ]) {
      test(path, () {
        final follow = switch (decide(
          RedirectsStayUnder(drive),
          Uri.parse('https://graph.example.com$path'),
          method: Method.get,
          alreadyFollowed: 0,
        )) {
          final FollowRedirect follow => follow,
          final RedirectNotFollowed notFollowed => fail('$notFollowed'),
        };
        expect(follow.fetch.site, origin);
        expect('${follow.fetch}', isNot(contains('SECRET')));
      });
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
      final hops = [Origin.parse('https://a.example')!];
      final ok = switch (ResponseStatus.parse(200)) {
        final SuccessfulStatus s => s,
        _ => fail('200 is successful'),
      };
      final response = SuccessfulResponse(ok, redirects: hops);
      hops.add(Origin.parse('https://b.example')!);
      expect(response.redirects, hasLength(1));
      expect(() => response.redirects.add(hops.last), throwsUnsupportedError);
    });
  });
}
