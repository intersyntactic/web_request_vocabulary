# is_web_request_vocabulary

A web request, from proposal to response.

- `ProposedRequest` is a request as a tool or the model proposes it, to an
  `Origin`. A caller writes no headers: the only one it can send is its
  `RequestBody`'s `contentType`, a `MediaType` from is_media_type, and the
  driver sets `host` and `authorization` itself. A GET
  (`ProposedRequest.get`) carries no body; only `ProposedRequest.change`
  (post, put, patch, delete) can.
- `GrantedRequest` is one the airlock granted, carrying the `RedirectRule`
  of the rule that granted it: `FollowsNoRedirect`, `RedirectsStayUnder`
  an `AddressPrefix`, `RedirectsTo` one of a set of other https sites (`HttpsOrigin`) a signed
  download is served from, or `RedirectsToAnyPublicSite`, never with an
  account and never off the public internet (the driver checks each
  resolved address with `isNotPublicAddress` before sending). It is made only by
  `GrantedRequest.under`, which is null when the rule doesn't cover the
  request. `GrantedRequest.decide` is the
  one rule every driver applies to a hop, with the request's own method:
  `FollowRedirect` (a `HopToFetch`, and whether the grant lets the account
  go), or a `RedirectNotFollowed`: `HopRefused` with a `WhyHopRefused` and
  the site the hop pointed at, or `NoHop` with a `WhyNoHop` when the 3xx
  named no web address. A hop that carries
  the account is bounded by the account's own origins and paths too, which
  the driver holds with the secret.
- A `GrantedRequest` also carries the grant's `ResponseBodyRule`:
  `KeepsWholeBody`, or `KeepsJsonFields`, an allowlist of a JSON body's
  fields (`JsonFieldsToKeep`) for a request that keeps text. Every field it
  doesn't name is dropped, and no name holding `@` can be built, so a JSON
  annotation such as Microsoft Graph's pre-signed
  `@microsoft.graph.downloadUrl` never comes back. The driver gives the
  body to `KeepsJsonFields.keepFrom`, which returns the kept fields or a
  `BodyNotKept` saying why not. With `keepsWhetherMorePages` it also keeps
  whether an OData listing has more pages, as `@morePages` true or false,
  and never the `@odata.nextLink` address itself.
- A driver may replace any kept 2xx body with `BodyTooLargeToRecord` so
  the outcome fits the logbook's limit on one write. It keeps every
  status, created id and redirect.
- `WebResponse` is the site's answer: a `SuccessfulResponse` (2xx, what the
  destination created, the body as `BodyToKeep` asked and the grant's
  `ResponseBodyRule` let through), a
  `RedirectNotFollowedResponse` (a 3xx, and the driver's reason), or an
  `UnsuccessfulResponse` (1xx, 4xx or 5xx, and why in the site's words),
  with the site of every redirect followed, and never its path or query.
- `CarriesOutWebRequests` is the driver interface that carries out a
  `GrantedRequest` and returns an `Outcome<WebResponse>`.
- `WebFetch` is a GET a tool asks for (where to, as whom, what to keep),
  and `ChangingRequests` is one or more requests a tool asks to send that
  change something, none a GET. Each reads its JSON with `fromJson`.
- `CreationReadingRule` reads the outcomes of requests that create
  something, such as the messages of one reply, as one
  `Outcome<List<CreatedId>>` (`outcomeOf`). A grant carries it as data:
  which 4xx statuses are a refusal (`RefusingStatus`, never a 5xx), an
  optional `OkField` for a site that refuses with a 2xx and `"ok": false`
  (with an optional `ReasonField`: where the site's reason is, and the
  `SiteReason`s, such as Slack's `channel_not_found`, that mean it created
  nothing; any other `false` is unknown), and the `JsonPath` to the
  created id. Only refusals it names and requests the driver never sent,
  with nothing created, are `NothingRan`; anything else that created
  nothing readable is `StoppedPartway`, with every id that was read. Its
  `keeps` is the `KeepsJsonFields` its grant keeps, derived from its own
  paths, so the two can't disagree. Its JSON is `toJson` / `fromJson`,
  read strictly with checked_json.

`encodeX` / `decodeX` carry the others as JSON. A decoder takes a
checked_json `JsonValue`, so read the field from its entry
(`decodeGrantedRequest(entry.value('request'))`) and a refusal names it by
its whole path: `` `request.body.contentType` is not a media type ``. A
refusal is a `JsonFieldException` naming only fields and positions, never
what they held. A decoder refuses any field it doesn't read, so a proposal
claiming a grant, or a field written for an older version, is refused and
never silently dropped.

It holds types and does nothing. It depends only on other vocabularies
(`is_outcome_vocabulary`, `is_account_vocabulary`,
`is_web_address_vocabulary`), on `checked_json`, and on `dart:core`,
`dart:convert` and `dart:typed_data`.

## Old readers

`tool/old_readers_take_new_origins` checks that a program still on
`is_web_address_vocabulary` 0.1.x reads every origin this package writes and
writes it back unchanged, for when old and new versions run side by side.
It isn't published. From that folder:

```sh
dart fetch_old_readers.dart && dart pub get && dart run bin/check.dart
```
