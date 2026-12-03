# Changelog

## 0.2.1

- Depends on `is_outcome_vocabulary` ^0.2.0, so `CarriesOutWebRequests`
  returns 0.2's `Outcome`. Its JSON is unchanged and nothing here changed
  shape, so 0.2.0 and 0.2.1 read each other. A program still on
  `is_outcome_vocabulary` 0.1 resolves 0.2.0.

## 0.2.0

Breaking, wire included.

- A caller writes no headers. `ProposedRequest.headers`,
  `validatedHeaders`, `isCredentialHeader`, `encodeHeaders` and
  `decodeHeaders` are gone. `ProposedRequest.body` is a `RequestBody`
  (text and a `ContentType`), the only header a caller can send. The
  driver sets `host` and `authorization` itself. `ProposedRequest` is made
  by `ProposedRequest.get`, which takes no body, or
  `ProposedRequest.change` with a `ChangingMethod` (post, put, patch,
  delete) and an optional body, so a GET with a body can't be built: dart:io
  refuses one, with an error that repeats the body. Neither can throw. A
  GET read back with a body is refused.
- `GrantedRequest.grantedPathPrefix` is now `GrantedRequest.redirects`, a
  sealed `RedirectRule`: `FollowsNoRedirect`, `RedirectsStayUnder` an
  `AddressPrefix`, or `RedirectsTo` one other https `Origin`
  (`RedirectsTo.of`, null for http).
  `GrantedRequest.under` returns null, rather than throwing, when the rule
  doesn't cover the request, or redirects to the request's own origin.
  `GrantedRequest.decide` decides each hop, given how many were already
  followed, with the request's own method, which the driver never passes:
  `FollowRedirect` (what to fetch and whether the grant lets the sign-in
  go), or `RedirectNotFollowed` with a `WhyNotFollowed`. No rule follows a
  hop for a method other than GET, or past its own count. What to fetch is a `HopToFetch`: its `uri` is the
  whole address, never written down; its `site`, which is also its
  `toString`, is what is recorded, so writing it into a log or an error
  writes no token. A hop whose port is too large to be one is
  `notAWebAddress`, never a throw.
  `RedirectsStayUnder` follows up to `mostFollowed` (3) hops, never to
  another origin, outside the prefix, to a path it can't check, or
  carrying a query, fragment or credentials.
  `RedirectsTo` follows exactly one hop, the first, to its https origin,
  query included, as a signed download carries its permission there, with
  no sign-in.
- `RedirectedTo` is gone. A followed redirect is recorded as its site
  alone, an `Origin`, in `WebResponse.redirects`: a path or a query can
  carry a token however it is encoded (`%3F` keeps `Uri.hasQuery` false),
  so neither is ever recorded. `encodeRedirectedTo` and
  `decodeRedirectedTo` are gone with it.
- `WebResponse` is sealed: `SuccessfulResponse` (a 2xx `SuccessfulStatus`,
  `created`, now a `CreatedId`, which `CreatedId.parse` refuses empty, and
  `body`), `RedirectNotFollowedResponse` (a 3xx
  `RedirectStatus` and the driver's `RedirectNotFollowed`, which records
  only the hop's site) or `UnsuccessfulResponse` (a 1xx, 4xx or 5xx
  `UnsuccessfulStatus`, `refusedBecause` in the site's words). From a hop
  fetched with no sign-in, whose address is its permission, a driver keeps
  no `refusedBecause` and no `created`.
  `ResponseStatus.parse` is null outside 100 to 599.
- `BytesBody` and `WebResponse.redirects` hold unmodifiable copies.
- Every decoder refuses a key it doesn't expect, so a 0.1 `headers` or
  `grantedPathPrefix`, or a misspelt field, is refused, never dropped.
- No decode refusal repeats the value or key it refused: an exception's
  message reaches logs with readers the logbook doesn't have. Every
  refusal names only the field, and every public decoder reads through
  one boundary that turns any other `FormatException` let out from below
  (the SDK's `Uri`, another vocabulary's parser) into a refusal of the
  field it was reading, so none leaves carrying its input, such as a
  port's digits. Requires `is_web_address_vocabulary` 0.1.4.

## 0.1.1

- `validatedHeaders`, and so `ProposedRequest`, refuse two header names
  that are the same ignoring case, such as `content-type` and
  `Content-Type`, with an `ArgumentError`; `decodeHeaders`, and so
  `decodeProposedRequest`, refuse them with a `FormatException` naming the
  field. HTTP treats them as one header and a client sends only one, so
  the airlock could check one value while another went out. No request
  that meant one thing could be built this way, so nothing correct
  changes.

## 0.1.0

- `Method`, `BodyToKeep`, `ProposedRequest`, `GrantedRequest`,
  `ResponseBody` (`NoBody`, `TextBody`, `BytesBody`), `RedirectedTo`,
  `WebResponse`, `isCredentialHeader` and `validatedHeaders`, with their
  encode / decode functions, moved unchanged from `is_effects` 0.20.0, JSON
  unchanged.
- `CarriesOutWebRequests`, the driver interface, moved from `is_effects`
  too. It no longer implements `CarriesOutActions`, which is being deleted.
