import 'dart:typed_data';

import 'package:is_sign_in_vocabulary/is_sign_in_vocabulary.dart';
import 'package:is_web_address_vocabulary/is_web_address_vocabulary.dart';

/// What a [ProposedRequest] asks of its origin.
enum Method { get, post, put, patch, delete }

/// A request body's media type, sent as its `content-type`: a
/// `type/subtype` with optional `; name=value` parameters, in visible
/// ASCII, so dart:io can always send it.
final class ContentType {
  const ContentType._(this.value);

  static const json = ContentType._('application/json');
  static const formUrlEncoded = ContentType._(
    'application/x-www-form-urlencoded',
  );
  static const textPlain = ContentType._('text/plain; charset=utf-8');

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
/// the address and `authorization` from the sign-in.
final class RequestBody {
  const RequestBody(this.text, this.contentType);

  final String text;
  final ContentType contentType;
}

/// What of a 2xx response's body a [ProposedRequest] asks to keep. Every
/// byte kept is recorded, so the airlock decides on this with the rest of
/// the request.
enum BodyToKeep { none, text, bytes }

/// A web request as a tool or the model proposes it, to [origin]. It
/// carries no grant: the airlock decides it, and only a [GrantedRequest]
/// reaches a [CarriesOutWebRequests].
///
/// [path] is appended to [origin]'s address. [signIn] names who it goes as;
/// null sends under no sign-in. Nothing a caller can write here is a
/// header: [body] carries the only one, its content type.
final class ProposedRequest {
  const ProposedRequest(
    this.origin, {
    this.method = Method.get,
    this.path = WebPath.root,
    this.signIn,
    this.body,
    this.keep = BodyToKeep.none,
  });

  final Origin origin;
  final Method method;
  final WebPath path;
  final SignIn? signIn;

  /// What reaches the destination. A [WebResponse] keeps no copy of it,
  /// since the request itself is already in the logbook.
  final RequestBody? body;

  /// What of the response's body comes back in [SuccessfulResponse.body].
  final BodyToKeep keep;
}

/// Which redirects a [GrantedRequest] may follow, carried whole from the
/// rule that granted it, so the driver confines a hop to exactly what was
/// granted and never to something derived from it.
sealed class RedirectRule {
  const RedirectRule();

  /// [hop], an absolute address a redirect points to, as the redirect this
  /// rule lets the driver follow, or null when it may not be followed.
  RedirectedTo? follows(Uri hop);
}

/// Follows no redirect: a 3xx answer is the response.
final class FollowsNoRedirect extends RedirectRule {
  const FollowsNoRedirect();

  @override
  RedirectedTo? follows(Uri hop) => null;

  @override
  bool operator ==(Object other) => other is FollowsNoRedirect;

  @override
  int get hashCode => (FollowsNoRedirect).hashCode;
}

/// Follows a redirect only to an address [under] covers, with no query,
/// fragment or credentials, since a signed address carries its token there
/// and the hop is recorded. A hop can never leave [under]'s origin.
final class RedirectsStayUnder extends RedirectRule {
  const RedirectsStayUnder(this.under);

  final AddressPrefix under;

  @override
  RedirectedTo? follows(Uri hop) {
    final to = RedirectedTo.parse(hop.toString());
    if (to == null) return null;
    final origin = Origin.parse(
      Uri(scheme: hop.scheme, host: hop.host, port: hop.port).toString(),
    );
    final path = WebPath.parse(hop.path);
    if (origin == null || path == null || !under.covers(origin, path)) {
      return null;
    }
    return to;
  }

  @override
  bool operator ==(Object other) =>
      other is RedirectsStayUnder && other.under == under;

  @override
  int get hashCode => under.hashCode;
}

/// A [ProposedRequest] the airlock granted, following [redirects]: what a
/// [CarriesOutWebRequests] is given. Made only by [GrantedRequest.under].
final class GrantedRequest {
  const GrantedRequest._(this.proposed, this.redirects);

  /// [proposed], granted to follow [redirects], or null when [redirects]
  /// stays under a prefix that doesn't cover [proposed] itself.
  static GrantedRequest? under(
    ProposedRequest proposed,
    RedirectRule redirects,
  ) => switch (redirects) {
    RedirectsStayUnder(:final under)
        when !under.covers(proposed.origin, proposed.path) =>
      null,
    FollowsNoRedirect() ||
    RedirectsStayUnder() => GrantedRequest._(proposed, redirects),
  };

  final ProposedRequest proposed;
  final RedirectRule redirects;
}

/// A response's body, as its [ProposedRequest.keep] asked.
sealed class ResponseBody {
  const ResponseBody();
}

/// Nothing kept: [BodyToKeep.none] was asked.
final class NoBody extends ResponseBody {
  const NoBody();
}

/// The body decoded as UTF-8, a leading byte order mark included, for
/// [BodyToKeep.text].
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

/// A redirect the driver followed, as recorded: an http(s) address with no
/// query, fragment or credentials. Made by [RedirectRule.follows], which
/// follows no other kind, or read back with [parse].
final class RedirectedTo {
  const RedirectedTo._(this.value);

  /// [raw] as a followed redirect, or null unless it is an absolute http(s)
  /// address with no query, fragment or credentials.
  static RedirectedTo? parse(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    final site = Origin.parse(
      Uri(scheme: uri.scheme, host: uri.host, port: uri.port).toString(),
    );
    if (site == null) return null;
    return RedirectedTo._(site.value.replace(path: uri.path));
  }

  final Uri value;

  @override
  bool operator ==(Object other) =>
      other is RedirectedTo && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => value.toString();
}

/// A response's HTTP status, 100 to 599: a [SuccessfulStatus] for 2xx and
/// an [UnsuccessfulStatus] for any other.
sealed class ResponseStatus {
  const ResponseStatus._(this.code);

  /// [code] as a status, or null when it is outside 100 to 599.
  static ResponseStatus? parse(int code) => switch (code) {
    >= 200 && < 300 => SuccessfulStatus._(code),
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

/// A status outside 2xx: informational, a redirect not followed, or a
/// client or server error.
final class UnsuccessfulStatus extends ResponseStatus {
  const UnsuccessfulStatus._(super.code) : super._();
}

/// The site's answer to a [GrantedRequest], after the [redirects] the
/// driver followed. A refused sign-in, where nothing was sent, is not
/// this: it is a `NothingRan`.
sealed class WebResponse {
  WebResponse(List<RedirectedTo> redirects)
    : redirects = List.unmodifiable(redirects);

  ResponseStatus get status;

  /// Each address a followed redirect led to, in order, the last being
  /// where [status] came from. Empty when none was followed.
  final List<RedirectedTo> redirects;
}

/// A 2xx answer: [created] is the id the destination made, when it made
/// one, and [body] is what [ProposedRequest.keep] asked for.
final class SuccessfulResponse extends WebResponse {
  SuccessfulResponse(
    this.status, {
    this.created,
    this.body = const NoBody(),
    List<RedirectedTo> redirects = const [],
  }) : super(redirects);

  @override
  final SuccessfulStatus status;
  final String? created;
  final ResponseBody body;
}

/// Any other answer, a 3xx not followed included. [refusedBecause] is why,
/// in the site's own words, so a reader can say why without a log only the
/// driver's host can see. No body is kept.
final class UnsuccessfulResponse extends WebResponse {
  UnsuccessfulResponse(
    this.status, {
    this.refusedBecause,
    List<RedirectedTo> redirects = const [],
  }) : super(redirects);

  @override
  final UnsuccessfulStatus status;
  final String? refusedBecause;
}
