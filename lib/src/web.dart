import 'dart:convert';
import 'dart:typed_data';

import 'package:checked_json/checked_json.dart';
import 'package:is_account_vocabulary/is_account_vocabulary.dart';
import 'package:is_web_address_vocabulary/is_web_address_vocabulary.dart';

import 'json_fields_to_keep.dart';
import 'word_text_and_saved_files.dart';

part 'json_fields.dart';

/// What a [ProposedRequest] asks of its origin.
enum Method {
  get,
  post,
  put,
  patch,
  delete;

  /// This method as one that may carry a body, or null for [get].
  ChangingMethod? get changing => switch (this) {
    get => null,
    post => ChangingMethod.post,
    put => ChangingMethod.put,
    patch => ChangingMethod.patch,
    delete => ChangingMethod.delete,
  };
}

/// The methods that change something at the origin, and so may carry a
/// [RequestBody]. A GET carries none: dart:io refuses one, with an error
/// that repeats the body.
enum ChangingMethod {
  post(Method.post),
  put(Method.put),
  patch(Method.patch),
  delete(Method.delete);

  const ChangingMethod(this.method);

  final Method method;
}

/// A request body's media type, sent as its `content-type`: a
/// `type/subtype` with optional `; name=value` parameters, in visible
/// ASCII with spaces and tabs only around a `;` or inside a quoted value,
/// so dart:io can always send it.
final class ContentType {
  const ContentType._(this.value);

  static const json = ContentType._('application/json');
  static const formUrlEncoded = ContentType._(
    'application/x-www-form-urlencoded',
  );
  static const textPlain = ContentType._('text/plain; charset=utf-8');
  static const wordDocument = ContentType._(
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  );

  /// [raw] as a media type, or null unless it is `type/subtype` made of
  /// HTTP tokens, each parameter a token `=` a token or a quoted string,
  /// with no leading or trailing whitespace.
  static ContentType? parse(String raw) =>
      _mediaType.hasMatch(raw) ? ContentType._(raw) : null;

  static const _token = r"[!#$%&'*+\-.^_`|~0-9A-Za-z]+";
  static const _quoted = r'"(?:[\t \x21\x23-\x5b\x5d-\x7e]|\\[\t\x20-\x7e])*"';
  static final _mediaType = RegExp(
    '^$_token/$_token(?:[ \t]*;[ \t]*$_token=(?:$_token|$_quoted))*\$',
  );

  final String value;

  /// Whether this is [wordDocument]'s media type, in any case and with any
  /// parameters.
  bool get namesWordDocument =>
      value.split(';').first.trim().toLowerCase() == wordDocument.value;

  @override
  bool operator ==(Object other) =>
      other is ContentType && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => value;
}

/// What a [ProposedRequest] sends: [text], as [contentType]. A request
/// carries no other header of the caller's; the driver sets `host` from
/// the address and `authorization` from the account.
/// A [text] holding a lone surrogate or a noncharacter is refused when
/// written as JSON or read back, as checked_json refuses it.
final class RequestBody {
  const RequestBody(this.text, this.contentType) : builtAs = null;

  const RequestBody._(this.text, this.contentType, this.builtAs);

  /// A Word document the driver builds from [markdown] with the
  /// is_docx_module writer of [writerVersion], sent as
  /// [ContentType.wordDocument]; null when [markdown] is over
  /// [mostMarkdownBytes] in UTF-8. Only [GrantedRequest.puttingWordDocument]
  /// grants it.
  static RequestBody? wordDocument(
    String markdown, {
    required DocxModuleVersion writerVersion,
  }) => utf8.encode(markdown).length <= mostMarkdownBytes
      ? RequestBody._(
          markdown,
          ContentType.wordDocument,
          WordDocumentFromMarkdown._(writerVersion),
        )
      : null;

  /// The most UTF-8 bytes of Markdown a [RequestBody.wordDocument] holds:
  /// the writer's parser reads no more.
  static const mostMarkdownBytes = 1024 * 1024;

  /// What reaches the destination when [builtAs] is null; otherwise what it
  /// is built from.
  final String text;
  final ContentType contentType;

  /// How the driver turns [text] into what it sends, set only by
  /// [RequestBody.wordDocument]. A driver that sends a body with one never
  /// sends [text] itself.
  final WordDocumentFromMarkdown? builtAs;
}

/// How a [RequestBody.wordDocument] is turned into what is sent: its text
/// is Markdown, parsed and written as a .docx by the is_docx_module writer
/// of [writerVersion].
final class WordDocumentFromMarkdown {
  const WordDocumentFromMarkdown._(this.writerVersion);

  final DocxModuleVersion writerVersion;

  @override
  bool operator ==(Object other) =>
      other is WordDocumentFromMarkdown && other.writerVersion == writerVersion;

  @override
  int get hashCode => writerVersion.hashCode;
}

/// What of a 2xx response's body a [ProposedRequest] asks to keep. Every
/// byte kept is recorded, so the airlock decides on this with the rest of
/// the request.
enum BodyToKeep { none, text, bytes }

/// A web request as a tool or the model proposes it, to [origin]. It
/// carries no grant: the airlock decides it, and only a [GrantedRequest]
/// reaches a [CarriesOutWebRequests].
///
/// [path] is appended to [origin]'s address. [account] names who it goes as;
/// null sends under no account. Nothing a caller can write here is a
/// header: [body] carries the only one, its content type. Made by
/// [ProposedRequest.get], which takes no body, or [ProposedRequest.change],
/// so a GET with a body can't be built; or by
/// [ProposedRequest.fetchingToFile] or [ProposedRequest.readingWordText],
/// the only ways to set [keepTo] or [readAs].
final class ProposedRequest {
  const ProposedRequest._(
    this.origin,
    this.method,
    this.path,
    this.account,
    this.body,
    this.keep, {
    this.keepTo,
    this.readAs,
  });

  /// A GET to [origin]: it carries no body.
  const ProposedRequest.get(
    Origin origin, {
    WebPath path = WebPath.root,
    Account? account,
    BodyToKeep keep = BodyToKeep.none,
  }) : this._(origin, Method.get, path, account, null, keep);

  /// A GET to [origin] whose body the driver saves to a file named by its
  /// sha256. [keep] is [BodyToKeep.none], so a reader that doesn't know
  /// [keepTo] keeps nothing.
  const ProposedRequest.fetchingToFile(
    Origin origin, {
    WebPath path = WebPath.root,
    Account? account,
  }) : this._(
         origin,
         Method.get,
         path,
         account,
         null,
         BodyToKeep.none,
         keepTo: const FileByHash(),
       );

  /// A GET to [origin] for a Word document, keeping only [window] of its
  /// text. [keep] is [BodyToKeep.none], so a reader that doesn't know
  /// [readAs] keeps nothing, whatever the site sends.
  const ProposedRequest.readingWordText(
    Origin origin, {
    required WordTextWindow window,
    WebPath path = WebPath.root,
    Account? account,
  }) : this._(
         origin,
         Method.get,
         path,
         account,
         null,
         BodyToKeep.none,
         readAs: window,
       );

  /// A request that changes something at [origin], with [method], carrying
  /// [body] when there is one.
  ProposedRequest.change(
    Origin origin, {
    required ChangingMethod method,
    WebPath path = WebPath.root,
    Account? account,
    RequestBody? body,
    BodyToKeep keep = BodyToKeep.none,
  }) : this._(origin, method.method, path, account, body, keep);

  final Origin origin;
  final Method method;
  final WebPath path;
  final Account? account;

  /// What reaches the destination. A [WebResponse] keeps no copy of it,
  /// since the request itself is already in the logbook.
  final RequestBody? body;

  /// What of the response's body comes back in [SuccessfulResponse.body].
  final BodyToKeep keep;

  /// Where the body is saved instead, set only by
  /// [ProposedRequest.fetchingToFile]. Only [GrantedRequest.savingToFile]
  /// grants it.
  final FileByHash? keepTo;

  /// Which of a Word document's text is kept, set only by
  /// [ProposedRequest.readingWordText]. Only [GrantedRequest.readingWordText]
  /// grants it.
  final WordTextWindow? readAs;
}

/// Which redirects a [GrantedRequest] may follow, carried whole from the
/// rule that granted it, so the driver confines a hop to exactly what was
/// granted and never to something derived from it. A driver asks
/// [GrantedRequest.decide], which gives the rule the request's own method.
sealed class RedirectRule {
  const RedirectRule();

  /// [GrantedRequest.decide], for a request sent with [method].
  RedirectDecision _decideFor(Uri hop, Method method, int alreadyFollowed) {
    final origin = _originOf(hop);
    if (origin == null) {
      return const NoHop(WhyNoHop.notAWebAddress);
    }
    final rule = switch (this) {
      FollowsNoRedirect() => null,
      final _FollowingRule rule => rule,
    };
    if (rule == null) {
      return HopRefused(WhyHopRefused.noRedirectGranted, to: origin);
    }
    if (method != Method.get) {
      return HopRefused(WhyHopRefused.notAGet, to: origin);
    }
    if (alreadyFollowed < 0 || alreadyFollowed >= rule._mostFollowed) {
      return HopRefused(WhyHopRefused.tooManyRedirects, to: origin);
    }
    return rule._decideHop(hop, origin);
  }
}

/// Follows no redirect: a 3xx answer is the response.
final class FollowsNoRedirect extends RedirectRule {
  const FollowsNoRedirect();

  @override
  bool operator ==(Object other) => other is FollowsNoRedirect;

  @override
  int get hashCode => (FollowsNoRedirect).hashCode;
}

/// A rule that follows some redirects: its own count, and its own check of
/// a hop once [GrantedRequest.decide] has checked what every rule checks.
sealed class _FollowingRule extends RedirectRule {
  const _FollowingRule();

  /// The most redirects this rule follows for one request.
  int get _mostFollowed;

  /// Whether this rule follows [hop], on [origin].
  RedirectDecision _decideHop(Uri hop, Origin origin);
}

/// Follows up to [mostFollowed] redirects, each only to an address [under]
/// covers, with no query, fragment or credentials, since the hop is sent
/// with the request's account. A hop can never leave [under]'s origin.
final class RedirectsStayUnder extends _FollowingRule {
  const RedirectsStayUnder(this.under);

  /// The most redirects a request follows under one prefix.
  static const mostFollowed = 3;

  final AddressPrefix under;

  @override
  int get _mostFollowed => mostFollowed;

  @override
  RedirectDecision _decideHop(Uri hop, Origin origin) {
    if (hop.hasQuery || hop.hasFragment || hop.userInfo.isNotEmpty) {
      return HopRefused(
        WhyHopRefused.carriesQueryFragmentOrCredentials,
        to: origin,
      );
    }
    if (origin != under.origin) {
      return HopRefused(WhyHopRefused.otherOrigin, to: origin);
    }
    final path = WebPath.parse(hop.path);
    if (path == null) {
      return HopRefused(WhyHopRefused.pathNotCheckable, to: origin);
    }
    if (!under.pathPrefix.covers(path)) {
      return HopRefused(WhyHopRefused.outsidePrefix, to: origin);
    }
    return FollowRedirect._(
      fetch: HopToFetch._(hop, origin),
      goesAsAccount: true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is RedirectsStayUnder && other.under == under;

  @override
  int get hashCode => under.hashCode;
}

/// Follows exactly one redirect, the first, to one of [sites], other sites
/// that serve a signed download, such as a team site and a OneDrive: the
/// address carries its own permission in its query, so the hop is fetched
/// with no account. It follows a hop with a query, so every site is https:
/// over http the token would cross the network readable.
final class RedirectsTo extends _FollowingRule {
  const RedirectsTo._(this.sites);

  /// Redirects to one of [sites], or null when there are none. Two
  /// spellings of one site are one member.
  static RedirectsTo? of(Iterable<HttpsOrigin> sites) {
    final members = Set<HttpsOrigin>.unmodifiable(sites);
    return members.isEmpty ? null : RedirectsTo._(members);
  }

  final Set<HttpsOrigin> sites;

  /// Whether [origin] is one of [sites]. A `Set<HttpsOrigin>` never contains
  /// a plain [Origin], so it is narrowed first; an http one is in no set.
  bool _includes(Origin origin) => switch (HttpsOrigin.of(origin)) {
    final HttpsOrigin site => sites.contains(site),
    null => false,
  };

  @override
  int get _mostFollowed => 1;

  @override
  RedirectDecision _decideHop(Uri hop, Origin origin) {
    if (!_includes(origin)) {
      return HopRefused(WhyHopRefused.otherOrigin, to: origin);
    }
    if (hop.hasFragment || hop.userInfo.isNotEmpty) {
      return HopRefused(
        WhyHopRefused.carriesQueryFragmentOrCredentials,
        to: origin,
      );
    }
    return FollowRedirect._(
      fetch: HopToFetch._(hop, origin),
      goesAsAccount: false,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is RedirectsTo &&
      other.sites.length == sites.length &&
      other.sites.containsAll(sites);

  @override
  int get hashCode => Object.hashAllUnordered(sites);
}

/// Follows up to [mostFollowed] redirects to any public http(s) site,
/// query included, never with an account: for a grant to any
/// address, such as a one-person box's. [GrantedRequest.under] refuses it
/// for a request that has an account, so no hop it follows can carry one.
///
/// A remote site chooses where each hop goes, and could point it at a
/// router's admin page or a device's own service, while the record keeps
/// only the hop's site. A public name can resolve to a local address, so
/// only the driver can tell: before any byte reaches a hop's address, it
/// checks each address the name resolved to with [isNotPublicAddress],
/// connects only to one that passed, and otherwise answers
/// [WhyHopRefused.notPublicAddress].
final class RedirectsToAnyPublicSite extends _FollowingRule {
  const RedirectsToAnyPublicSite();

  /// The most redirects a request follows under this rule.
  static const mostFollowed = 5;

  @override
  int get _mostFollowed => mostFollowed;

  @override
  RedirectDecision _decideHop(Uri hop, Origin origin) {
    if (hop.hasFragment || hop.userInfo.isNotEmpty) {
      return HopRefused(
        WhyHopRefused.carriesQueryFragmentOrCredentials,
        to: origin,
      );
    }
    return FollowRedirect._(
      fetch: HopToFetch._(hop, origin),
      goesAsAccount: false,
    );
  }

  @override
  bool operator ==(Object other) => other is RedirectsToAnyPublicSite;

  @override
  int get hashCode => (RedirectsToAnyPublicSite).hashCode;
}

/// Whether [rawAddress], an IPv4 address's 4 bytes or an IPv6 address's
/// 16, is outside the public internet, so a driver never connects to it on
/// a remote site's say-so: local networks, and ranges no public site is
/// reached at.
///
/// An IPv6 address is public only inside global unicast (2000::/3), and
/// there not in IETF protocol assignments (2001::/23, which holds Teredo),
/// documentation (2001:db8::/32, 3fff::/20), or 6to4 (2002::/16) carrying a
/// refused IPv4 address. Anything else is refused: loopback, link-local,
/// unique-local, multicast, IPv4-compatible (::a.b.c.d) and any range not
/// yet assigned. The two outside it that stand for an IPv4 address,
/// ::ffff:a.b.c.d and well-known NAT64 64:ff9b::a.b.c.d, are judged as that
/// address.
///
/// An IPv4 address is refused in this host (0.0.0.0/8), private
/// (10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16), shared (100.64.0.0/10,
/// which a tailnet uses), loopback (127.0.0.0/8), link-local
/// (169.254.0.0/16, which holds cloud metadata at 169.254.169.254), IETF
/// protocol assignments (192.0.0.0/24), documentation (192.0.2.0/24,
/// 198.51.100.0/24, 203.0.113.0/24), the 6to4 relay (192.88.99.0/24),
/// benchmarking (198.18.0.0/15, which some sites use inside), multicast
/// (224.0.0.0/4) and reserved (240.0.0.0/4, broadcast included).
///
/// Any other length is refused, so an address it can't read is never
/// connected to.
bool isNotPublicAddress(List<int> rawAddress) => switch (rawAddress) {
  [final a, final b, final c, _] => _isNotPublicIPv4(a, b, c),
  [...] when rawAddress.length == 16 => _isNotPublicIPv6(rawAddress),
  _ => true,
};

bool _isNotPublicIPv4(int a, int b, int c) =>
    a == 0 ||
    a == 10 ||
    (a == 100 && b & 0xc0 == 64) ||
    a == 127 ||
    (a == 169 && b == 254) ||
    (a == 172 && b & 0xf0 == 16) ||
    (a == 192 && b == 0 && (c == 0 || c == 2)) ||
    (a == 192 && b == 88 && c == 99) ||
    (a == 192 && b == 168) ||
    (a == 198 && b & 0xfe == 18) ||
    (a == 198 && b == 51 && c == 100) ||
    (a == 203 && b == 0 && c == 113) ||
    a >= 224;

bool _isNotPublicIPv6(List<int> address) {
  int piece(int i) => address[2 * i] << 8 | address[2 * i + 1];
  final embeddedIPv4 = address.sublist(12);
  final mappedFromIPv4 =
      address.take(10).every((b) => b == 0) && piece(5) == 0xffff;
  final wellKnownNat64 =
      piece(0) == 0x64 &&
      piece(1) == 0xff9b &&
      address.sublist(4, 12).every((b) => b == 0);
  if (mappedFromIPv4 || wellKnownNat64) {
    return isNotPublicAddress(embeddedIPv4);
  }
  if (address[0] & 0xe0 != 0x20) return true;
  if (piece(0) == 0x2002) return isNotPublicAddress(address.sublist(2, 6));
  return (piece(0) == 0x2001 && piece(1) < 0x200) ||
      (piece(0) == 0x2001 && piece(1) == 0xdb8) ||
      (piece(0) == 0x3fff && piece(1) < 0x1000);
}

/// [hop]'s http(s) site, or null when it is not an absolute http(s)
/// address. A site carries no query or credentials, so it is safe to record
/// whatever the hop carried.
Origin? _originOf(Uri hop) {
  final port = _portOf(hop);
  if (port == null) return null;
  return Origin.parse(
    Uri(scheme: hop.scheme, host: hop.host, port: port).toString(),
  );
}

/// [uri]'s port, or null when it is too large to be one. [Uri.tryParse]
/// accepts such a port and [Uri.port] then throws, so a hop the rule should
/// answer for would throw instead.
int? _portOf(Uri uri) {
  try {
    return uri.port;
  } on FormatException {
    return null;
  }
}

/// What a driver does with one redirect: [FollowRedirect] or
/// [RedirectNotFollowed].
sealed class RedirectDecision {
  const RedirectDecision();
}

/// Follow the redirect: request [fetch], with the request's account only
/// when [goesAsAccount], and record it as `fetch.site`. Made only by
/// [GrantedRequest.decide].
final class FollowRedirect extends RedirectDecision {
  const FollowRedirect._({required this.fetch, required this.goesAsAccount});

  final HopToFetch fetch;
  final bool goesAsAccount;
}

/// The address a driver fetches for a followed redirect. [uri] is the whole
/// address, to send and never to write down, since a path or a query can
/// carry a token however it is encoded. [site] is what is recorded, and
/// [toString] is the site too, so writing a hop into a log or an error
/// writes no token.
///
/// [uri]'s host is [site]'s, so the driver connects to the host the rule
/// judged, never to another spelling of it that a resolver might read
/// differently (`https://2130706433` is fetched as `https://127.0.0.1`).
final class HopToFetch {
  const HopToFetch._exactly(this.uri, this.site);

  /// [hop], with its host replaced by [site]'s, the site it was judged as.
  factory HopToFetch._(Uri hop, Origin site) =>
      HopToFetch._exactly(hop.replace(host: site.value.host), site);

  final Uri uri;
  final Origin site;

  @override
  String toString() => site.toString();
}

/// A redirect a driver did not follow, and why, said by the driver, never
/// by the site: [HopRefused] when the 3xx named a web address, recording
/// its site, or [NoHop] when it named none. The rest of where a hop pointed
/// is not recorded, since a signed address carries its token there.
sealed class RedirectNotFollowed extends RedirectDecision {
  const RedirectNotFollowed._();
}

/// The 3xx pointed at a web address on [to], and the driver refused to go
/// there because [why].
final class HopRefused extends RedirectNotFollowed {
  const HopRefused(this.why, {required this.to}) : super._();

  final WhyHopRefused why;
  final Origin to;

  @override
  bool operator ==(Object other) =>
      other is HopRefused && other.why == why && other.to == to;

  @override
  int get hashCode => Object.hash(why, to);

  @override
  String toString() => 'HopRefused(${why.name}, to: $to)';
}

/// The 3xx named no web address to go to, because [why].
final class NoHop extends RedirectNotFollowed {
  const NoHop(this.why) : super._();

  final WhyNoHop why;

  @override
  bool operator ==(Object other) => other is NoHop && other.why == why;

  @override
  int get hashCode => why.hashCode;

  @override
  String toString() => 'NoHop(${why.name})';
}

/// Why a driver named no hop for a 3xx.
enum WhyNoHop {
  /// The hop is not an absolute http(s) address.
  notAWebAddress,

  /// The 3xx named no address to go to.
  noLocation,
}

/// Why a driver refused a hop to a web address.
enum WhyHopRefused {
  /// The grant follows no redirect.
  noRedirectGranted,

  /// The hop carries a query, fragment or credentials, where a signed
  /// address keeps its token.
  carriesQueryFragmentOrCredentials,

  /// The hop is on another origin than the grant stays under.
  otherOrigin,

  /// The hop is on the grant's origin, outside its path prefix.
  outsidePrefix,

  /// The hop is on the grant's origin, but its path is not one this
  /// vocabulary can check against a prefix: a `..`, an escape a parser
  /// would rewrite, or anything else `WebPath.parse` refuses.
  pathNotCheckable,

  /// The request was not a [Method.get]; a driver follows only those.
  notAGet,

  /// The request's account is not for the hop's origin.
  accountNotForOrigin,

  /// The hop is outside the paths the request's account is pinned to on
  /// its origin: the credential's own limit, apart from the grant's.
  outsideAccountPins,

  /// The rule had already followed as many redirects as it follows.
  tooManyRedirects,

  /// Under [RedirectsToAnyPublicSite], every address the hop's name
  /// resolved to is one [isNotPublicAddress] refuses. Only the driver
  /// says this, before any byte reaches the address.
  notPublicAddress,
}

/// A [ProposedRequest] the airlock granted, following [redirects] and
/// keeping what [keeps] lets through of its body: what a
/// [CarriesOutWebRequests] is given. Made only by [GrantedRequest.under],
/// or by the grant made for one kind of request: [savingToFile],
/// [readingWordText] or [puttingWordDocument].
final class GrantedRequest {
  const GrantedRequest._(
    this.proposed,
    this.redirects,
    this.keeps, {
    this.savesToFile,
    this.readsWordText,
    this.buildsWordDocument,
  });

  /// [proposed], granted to follow [redirects] and keep what [keeps] lets
  /// through, or null when [redirects]
  /// stays under a prefix that doesn't cover [proposed] itself; redirects
  /// to sites that include [proposed]'s own origin, where a hop without its
  /// account would
  /// escape what a prefix confines; redirects to any public site while
  /// [proposed] has an account, which such a rule is never paired with; or
  /// [keeps] doesn't [ResponseBodyRule.pairsWith] what [proposed] keeps.
  /// Null, too, for a proposal with a [ProposedRequest.keepTo], a
  /// [ProposedRequest.readAs] or a body with a [RequestBody.builtAs], which
  /// only [savingToFile], [readingWordText] and [puttingWordDocument]
  /// grant: code that knows nothing of them refuses them. And null for a
  /// body that [ContentType.namesWordDocument] without being built, so text
  /// is never sent labelled as a Word document.
  static GrantedRequest? under(
    ProposedRequest proposed,
    RedirectRule redirects, {
    required ResponseBodyRule keeps,
  }) {
    if (proposed.keepTo != null || proposed.readAs != null) return null;
    if (proposed.body case final body?
        when body.builtAs != null || body.contentType.namesWordDocument) {
      return null;
    }
    if (!keeps.pairsWith(proposed.keep)) return null;
    return _granted(proposed, redirects, keeps);
  }

  /// [proposed], a [ProposedRequest.fetchingToFile], granted to save its
  /// body to a file of at most [SavesBodyToFile.mostBytes], keeping
  /// [KeepsWholeBody]; null when [proposed] has no [ProposedRequest.keepTo],
  /// or under() would refuse [redirects]. The caller must already have
  /// checked that the flight rule covering [proposed] consents to saving
  /// files, and taken [saves] from that rule.
  static GrantedRequest? savingToFile(
    ProposedRequest proposed,
    RedirectRule redirects, {
    required SavesBodyToFile saves,
  }) {
    if (proposed.keepTo == null) return null;
    return _granted(
      proposed,
      redirects,
      const KeepsWholeBody(),
      savesToFile: saves,
    );
  }

  /// [proposed], a [ProposedRequest.readingWordText], granted to keep its
  /// window of text, keeping [KeepsWholeBody]; null when [proposed] has no
  /// [ProposedRequest.readAs], when [reads] doesn't [ReadsWordText.covers]
  /// its window, or under() would refuse [redirects]. The caller must already have checked that
  /// the flight rule covering [proposed] consents to reading Word text, and
  /// taken [reads] from that rule.
  static GrantedRequest? readingWordText(
    ProposedRequest proposed,
    RedirectRule redirects, {
    required ReadsWordText reads,
  }) {
    final window = proposed.readAs;
    if (window == null || !reads.covers(window)) return null;
    return _granted(
      proposed,
      redirects,
      const KeepsWholeBody(),
      readsWordText: reads,
    );
  }

  /// [proposed], a PUT of a [RequestBody.wordDocument], granted to build
  /// the document with the writer [builds] names, send it, and keep what
  /// [keeps] lets through of the answer. Null unless [proposed] is a
  /// [Method.put] keeping [BodyToKeep.text] whose body [builds]
  /// [BuildsWordDocument.covers]; and null when [redirects] is not
  /// [FollowsNoRedirect] or [keeps] keeps whether there are more pages, so
  /// no grant that keeps a whole body, or an answer's links, can be built
  /// this way. The caller must already have checked that the flight rule
  /// covering [proposed] consents to writing Word documents, and taken
  /// [builds] and [keeps] from that rule.
  ///
  /// Whether a PUT replaces a document already at [ProposedRequest.path]
  /// is the site's to say, not this grant's: Graph replaces one unless the
  /// path's query holds `@microsoft.graph.conflictBehavior=fail`, so a rule
  /// that must never replace one covers only paths holding it.
  static GrantedRequest? puttingWordDocument(
    ProposedRequest proposed,
    RedirectRule redirects, {
    required BuildsWordDocument builds,
    required KeepsJsonFields keeps,
  }) {
    final body = proposed.body;
    if (proposed.method != Method.put ||
        body == null ||
        !builds.covers(body) ||
        redirects != const FollowsNoRedirect() ||
        keeps.keepsWhetherMorePages ||
        !keeps.pairsWith(proposed.keep)) {
      return null;
    }
    return _granted(proposed, redirects, keeps, buildsWordDocument: builds);
  }

  /// [proposed] granted [redirects], unless they escape what it may reach.
  static GrantedRequest? _granted(
    ProposedRequest proposed,
    RedirectRule redirects,
    ResponseBodyRule keeps, {
    SavesBodyToFile? savesToFile,
    ReadsWordText? readsWordText,
    BuildsWordDocument? buildsWordDocument,
  }) {
    return switch (redirects) {
      RedirectsStayUnder(:final under)
          when !under.covers(proposed.origin, proposed.path) =>
        null,
      final RedirectsTo rule when rule._includes(proposed.origin) => null,
      RedirectsToAnyPublicSite() when proposed.account != null => null,
      FollowsNoRedirect() ||
      RedirectsStayUnder() ||
      RedirectsTo() ||
      RedirectsToAnyPublicSite() => GrantedRequest._(
        proposed,
        redirects,
        keeps,
        savesToFile: savesToFile,
        readsWordText: readsWordText,
        buildsWordDocument: buildsWordDocument,
      ),
    };
  }

  final ProposedRequest proposed;
  final RedirectRule redirects;

  /// What of a 2xx body comes back: under [KeepsJsonFields], only what its
  /// [KeepsJsonFields.keepFrom] returns.
  final ResponseBodyRule keeps;

  /// The rule's consent to save the body to a file, set only by
  /// [savingToFile]. The driver saves a file only under it, and a body
  /// over its [SavesBodyToFile.mostBytes] is `StoppedPartway`.
  final SavesBodyToFile? savesToFile;

  /// The rule's consent to keep a window of a Word document's text, set
  /// only by [readingWordText]. The driver cuts one only under it.
  final ReadsWordText? readsWordText;

  /// The rule's consent to build a Word document from the body's Markdown,
  /// set only by [puttingWordDocument]. The driver builds and sends one
  /// only under it.
  final BuildsWordDocument? buildsWordDocument;

  /// Whether the driver may follow a redirect to [hop], the absolute
  /// address it points to, having already followed [alreadyFollowed]: a
  /// [FollowRedirect] saying what to fetch and record, or a
  /// [RedirectNotFollowed] saying why not. Only a [Method.get] is followed,
  /// since following another would send its body again, and its method is
  /// [proposed]'s own, never one the driver passes; and never past the
  /// rule's own count.
  RedirectDecision decide(Uri hop, {required int alreadyFollowed}) =>
      redirects._decideFor(hop, proposed.method, alreadyFollowed);
}

/// A response's body, as its [ProposedRequest.keep] asked and its
/// [GrantedRequest.keeps] let through.
sealed class ResponseBody {
  const ResponseBody();
}

/// Nothing kept: [BodyToKeep.none] was asked.
final class NoBody extends ResponseBody {
  const NoBody();
}

/// Text, for [BodyToKeep.text]. Under [KeepsWholeBody], the body decoded
/// as UTF-8, a leading byte order mark included; under [KeepsJsonFields],
/// only the named fields, encoded again as JSON, with no byte order mark,
/// plus `@morePages` when the rule [KeepsJsonFields.keepsWhetherMorePages].
///
/// The site's text: JSON written from it is refused when it holds a lone
/// surrogate or a noncharacter, so the driver replaces each with U+FFFD
/// before building one.
final class TextBody extends ResponseBody {
  const TextBody(this.text);

  final String text;
}

/// The body's exact bytes, such as a .docx's zip, for [BodyToKeep.bytes].
/// A copy, unmodifiable, so a buffer the caller reuses can't change it.
final class BytesBody extends ResponseBody {
  BytesBody(Uint8List bytes)
    : bytes = Uint8List.fromList(bytes).asUnmodifiableView();

  final Uint8List bytes;
}

/// A 2xx body the driver received whole and then left out, so the outcome
/// it records fits the logbook's limit on one write. The request was
/// carried out, and its status, created id and redirects are all kept:
/// only this body is dropped. Its length isn't kept either.
final class BodyTooLargeToRecord extends ResponseBody {
  const BodyTooLargeToRecord();
}

/// A response's HTTP status, 100 to 599: a [SuccessfulStatus] for 2xx, a
/// [RedirectStatus] for 3xx and an [UnsuccessfulStatus] for any other.
sealed class ResponseStatus {
  const ResponseStatus._(this.code);

  /// [code] as a status, or null when it is outside 100 to 599.
  static ResponseStatus? parse(int code) => switch (code) {
    >= 200 && < 300 => SuccessfulStatus._(code),
    >= 300 && < 400 => RedirectStatus._(code),
    >= 100 && < 600 => UnsuccessfulStatus._(code),
    _ => null,
  };

  final int code;

  @override
  bool operator ==(Object other) =>
      other is ResponseStatus && other.code == code;

  @override
  int get hashCode => code.hashCode;

  @override
  String toString() => '$code';
}

/// A 2xx status.
final class SuccessfulStatus extends ResponseStatus {
  const SuccessfulStatus._(super.code) : super._();
}

/// A 3xx status. A 304 Not Modified is one too: it answers only a
/// conditional request, which a caller can't send (it writes no headers), so
/// a driver that sees one reports it as a [RedirectNotFollowedResponse] with
/// [WhyNoHop.noLocation].
final class RedirectStatus extends ResponseStatus {
  const RedirectStatus._(super.code) : super._();
}

/// A 1xx, 4xx or 5xx status.
final class UnsuccessfulStatus extends ResponseStatus {
  const UnsuccessfulStatus._(super.code) : super._();
}

/// The site's answer to a [GrantedRequest], after the [redirects] the
/// driver followed. A refused account, where nothing was sent, is not
/// this: it is a `NothingRan`.
sealed class WebResponse {
  WebResponse(List<Origin> redirects)
    : redirects = List.unmodifiable(redirects);

  ResponseStatus get status;

  /// The site each followed redirect led to, in order, the last being where
  /// [status] came from: a site only, since a redirect's path or query can
  /// carry a token however it is encoded. Empty when none was followed.
  final List<Origin> redirects;
}

/// The id a destination gave what a request created, such as a message's
/// id or a new resource's path, in the destination's own form, which only
/// that destination's API defines. Never empty.
/// Like a [TextBody]'s text, the driver replaces a lone surrogate or a
/// noncharacter in it with U+FFFD before building one.
final class CreatedId {
  const CreatedId._(this.value);

  /// [raw] as a created id, or null when it is empty.
  static CreatedId? parse(String raw) => raw.isEmpty ? null : CreatedId._(raw);

  final String value;

  @override
  bool operator ==(Object other) => other is CreatedId && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => value;
}

/// A 2xx answer: [created] is the id the destination made, when it made
/// one, and [body] is what [ProposedRequest.keep] asked for.
final class SuccessfulResponse extends WebResponse {
  SuccessfulResponse(
    SuccessfulStatus status, {
    CreatedId? created,
    ResponseBody body = const NoBody(),
    List<Origin> redirects = const [],
    BuiltWordDocument? builtDocument,
  }) : this._(status, created, body, redirects, builtDocument: builtDocument);

  /// The answer to a [GrantedRequest.savingToFile]: the body went to
  /// [savedFile], and [body] is [NoBody].
  SuccessfulResponse.savedToFile(
    SuccessfulStatus status,
    SavedFile savedFile, {
    List<Origin> redirects = const [],
  }) : this._(status, null, const NoBody(), redirects, savedFile: savedFile);

  /// The answer to a [GrantedRequest.readingWordText]: [text] is the
  /// window [cut] from the document. Null when the window's
  /// [WordTextWindow.cutFrom] names a different document than [cut]'s, so
  /// [body] is [NoBody] and the new sha256 says the document changed. A
  /// window too large to record is [SuccessfulResponse.cutTooLargeToRecord].
  SuccessfulResponse.cutFromWordDocument(
    SuccessfulStatus status,
    WordTextCut cut, {
    TextBody? text,
    List<Origin> redirects = const [],
  }) : this._(
         status,
         null,
         text ?? const NoBody(),
         redirects,
         wordTextCut: cut,
       );

  /// The answer to a [GrantedRequest.readingWordText] whose window was cut
  /// but is too large for the logbook to record: [body] is
  /// [BodyTooLargeToRecord], and [cut] still says what it came from.
  SuccessfulResponse.cutTooLargeToRecord(
    SuccessfulStatus status,
    WordTextCut cut, {
    List<Origin> redirects = const [],
  }) : this._(
         status,
         null,
         const BodyTooLargeToRecord(),
         redirects,
         wordTextCut: cut,
       );

  SuccessfulResponse._(
    this.status,
    this.created,
    this.body,
    List<Origin> redirects, {
    this.savedFile,
    this.wordTextCut,
    this.builtDocument,
  }) : super(redirects);

  @override
  final SuccessfulStatus status;
  final CreatedId? created;
  final ResponseBody body;

  /// Where the body went, for a [GrantedRequest.savingToFile].
  final SavedFile? savedFile;

  /// What a window of text was cut from, for a
  /// [GrantedRequest.readingWordText].
  final WordTextCut? wordTextCut;

  /// The document the driver built and sent, for a
  /// [GrantedRequest.puttingWordDocument].
  final BuiltWordDocument? builtDocument;
}

/// A 3xx answer the driver did not follow, and [notFollowed], the driver's
/// reason. No body is kept.
final class RedirectNotFollowedResponse extends WebResponse {
  RedirectNotFollowedResponse(
    this.status,
    this.notFollowed, {
    List<Origin> redirects = const [],
    this.builtDocument,
  }) : super(redirects);

  @override
  final RedirectStatus status;
  final RedirectNotFollowed notFollowed;

  /// The document the driver built and sent, for a
  /// [GrantedRequest.puttingWordDocument]: a PUT is never followed, so its
  /// 3xx came after the bytes went.
  final BuiltWordDocument? builtDocument;
}

/// A 1xx, 4xx or 5xx answer. [refusedBecause] is why, in the site's own
/// words, so a reader can say why without a log only the driver's host can
/// see. No body is kept.
///
/// Like a [TextBody]'s text, the driver replaces a lone surrogate or a
/// noncharacter in [refusedBecause] with U+FFFD before building one.
final class UnsuccessfulResponse extends WebResponse {
  UnsuccessfulResponse(
    this.status, {
    this.refusedBecause,
    List<Origin> redirects = const [],
    this.builtDocument,
  }) : super(redirects);

  @override
  final UnsuccessfulStatus status;
  final String? refusedBecause;

  /// The document the driver built and sent, for a
  /// [GrantedRequest.puttingWordDocument]: a refusal, such as Graph's 409
  /// for a name already taken under `conflictBehavior=fail`, still came
  /// after the bytes went.
  final BuiltWordDocument? builtDocument;
}
