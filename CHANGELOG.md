# Changelog

## 0.15.0

- **Breaking:** depends on is_outcome_vocabulary ^0.6.0, whose
  `WhatWouldFixIt` has a fourth case, `getApproval`. This package's API
  returns that package's `Outcome`, so a switch over its `whatWouldFixIt`
  must handle the new case. `CreationReadingRule.outcomeOf` carries it as it
  does the others.
- **Breaking:** `ContentType` is gone. A body's and a saved file's
  `contentType` is a `MediaType` from is_media_type ^0.1.0, which takes the
  same text and has the same three constants. This package does not export
  it. The JSON is unchanged.
- **Breaking:** depends on is_account_vocabulary ^0.3.0, whose `Account` a
  request carries. Nothing else here changes for it.
- **Breaking:** a site's reason for refusing is kept only when it is a code
  word: `SiteReason.parse` takes 1 to 48 ASCII letters, digits, `_`, `.` or
  `-`, where it took any text of up to 200 code units. An approval button's
  secret is 64 characters, so a whole one is never a `refusedBecause` or
  quoted in an outcome's `why`. A response body that is kept still holds
  the site's reason as it sent it.
  - `UnsuccessfulResponse.refusedBecause` is a `SiteReason?`, not a
    `String?`. Its JSON is still the text, and reading refuses any other.
  - `CreationReadingRule.outcomeOf` says when the reason in a 2xx body is no
    code word, without quoting it. On a 4xx or 5xx such a reason reads as
    none given. A rule's `refusedWhen` takes only code words.
  - `CreationReadingRule.reasonLength` is gone; the limit is
    `SiteReason.mostCharacters`.
- `KeepsJsonFields.keepFrom` no longer returns text checked_json refuses
  when adding `@morePages` takes a body exactly at one of its limits past
  it: that body is `BodyNotJson`, as any other past the limits.
- **Breaking:** `SendsBuiltFile`, a rule's consent to send a built file,
  names the one method it may be sent by: `upTo(mostBytes, method:)`.
  `GrantedRequest.sendingBuiltFile` returns null for a request with any
  other. Its JSON, in a rule row and in a grant, has a required `method`
  beside `mostBytes`: `post`, `put`, `patch` or `delete`. Whoever grants the
  request must still check that the trajectory built that file as that
  content type.

## 0.14.0

The web driver only makes web requests. A fetched body goes to a file, and
a file a program built is sent as a body; reading a document and building
one are programs that run on those files, outside this package. So
everything 0.13.2 added for a driver to run a program goes, and a request
body becomes a closed set.

- `RequestBody` is sealed: `TextRequestBody`, text written into the
  request, or `BuiltFile(sha256, contentType)`, a file a program built that
  the driver sends byte for byte. Every driver must say what it does with
  each. A built file is looked for among built files only, so a fetched
  file can't be sent on.
- `TextRequestBody.of(text, contentType)` returns null when the text holds
  a lone surrogate or a noncharacter, so a body can always be written as
  JSON. The old public `RequestBody(text, contentType)` constructor is gone.
- `ProposedRequest.change` requires a body, and
  `ProposedRequest.changeWithNoBody` makes one with none, so a
  `TextRequestBody.of` that refused its text can't quietly become a request
  with no body.
- A file grant names its suit (is_trajectory_os_user_vocabulary's
  `NumberedSuit`, never `root`, whose folders no trajectory's close
  empties): `GrantedRequest.savingToFile(..., suit:)` and
  `sendingBuiltFile(..., suit:)` require the numbered suit running the request's
  trajectory, and the grant holds it with the rule's consent as a
  `GrantedFileSave` or `GrantedFileSend`. So `savesToFile` and
  `sendsBuiltFile` are now those, not the bare consents. Only that suit's
  fetched folder takes a saved file and only its built folder gives a sent
  one, so one trajectory's files never reach another's request; and a file
  grant without a suit, or a plain grant with one, can't be built. On the
  wire each carries `suit` beside `mostBytes`, and is refused without it.
- `SendsBuiltFile.upTo(mostBytes)` (1 byte to 16 MiB) is a flight rule's
  consent to send a built file, and `GrantedRequest.sendingBuiltFile` the
  only grant for one, taking the rule's own `ResponseBodyRule` and only
  `FollowsNoRedirect`. The grant carries it as `sendsBuiltFile`.
  `GrantedRequest.under` refuses a `BuiltFile` body.
  `encodeSendsBuiltFile`/`decodeSendsBuiltFile` hold it whole.
- Removed: `ProgramRelease`, `RequestBody.builtFrom`, `BuildsBody`,
  `GrantedRequest.sendingBuiltBody`, `BuiltBody` and every response's
  `builtBody`; `TextWindow`, `ReadsText`, `TextCut`,
  `ProposedRequest.readingText`, `WebFetch.readingText`,
  `GrantedRequest.readingText`, `ProposedRequest.readAs`,
  `SuccessfulResponse.cutFromBody` and `cutTooLargeToRecord`, with their
  codecs and wire keys.
- `WebFetch.toFile(origin, {path, account})` is a tool's fetch whose body
  is saved to a file, the way a model's fetch action reaches
  `ProposedRequest.fetchingToFile`. On the wire it is a fetch with
  `keepTo: "fileByHash"`, which needs `keep` to be `none`.
- Kept: `ProposedRequest.fetchingToFile`, `FileByHash`, `SavesBodyToFile`,
  `SavedFile` and path templates.
- A file is named by is_content_id's `ObjectId`, the same name
  program_request_vocabulary uses for it, in place of this package's own
  `Sha256`, which is removed. Its text, 64 lowercase hex characters, is
  unchanged on the wire. `BuiltFile.sha256` and `SavedFile.sha256` are
  `ObjectId`s.


## 0.13.2

Adds a request whose body the driver builds with a named program, and
renames 0.13.1's Word text read to a read by a named program, so nothing in
this package is about one document format: which program runs, and every
other choice, is the flight rule's. No enum or sealed type a caller
switches on gains a case. A 0.13.1 reader refuses the new keys, so the
programs that use them deploy together.

**This renames 0.13.1's published read API in a patch release.** 0.13.1
shipped on 22 Dec, and the only published package that uses its read
names is is_flight_rules 0.32.1, which is replaced by 0.32.2 on this
release and retracted. Nothing deployed reads or writes a window yet.
Moving to 0.14.0 instead would need new releases of the four packages
that pin ^0.13.0.

- `ProgramRelease`: a program's name (dotted lowercase words, such as
  `is_docx_module.markdown_to_docx`) and the release that runs,
  `major.minor.patch`. Two releases are two programs. It names both a body
  builder and a text reader, and replaces `DocxModuleVersion`.
- The read is renamed: `WordTextWindow` to `TextWindow`, whose
  `readerVersion` becomes `reader`, a `ProgramRelease`; `ReadsWordText` to
  `ReadsText`; `WordTextCut` to `TextCut`; `readingWordText` to
  `readingText` on `ProposedRequest`, `WebFetch` and `GrantedRequest`;
  `SuccessfulResponse.cutFromWordDocument` to `cutFromBody`; the grant's
  `readsWordText` to `readsText`, and their codecs to match. On the wire,
  `readsWordText` becomes `readsText`, `wordTextCut` becomes `textCut`, and
  `readerVersion` becomes `reader: {name, version}`.
- `RequestBody.builtFrom(source, builder:, contentType:)` is a body the
  driver builds from its text with that builder and sends as that type; the
  text itself is never sent. It holds at most `BuildsBody.largestSource`
  (1 MiB in UTF-8). Its `builtBy` names the builder.
- `BuildsBody.of(builder:, sends:, method:, mostSourceBytes:)` is a flight
  rule's consent: which builder, the media type it sends, the method, and
  the most source bytes (1 to 1 MiB). `GrantedRequest.sendingBuiltBody`
  grants a built body only when it covers it, and takes the rule's own
  `ResponseBodyRule`; which of the answer is kept is the rule's to choose.
  It takes only `FollowsNoRedirect`, since a followed hop would send the
  built bytes elsewhere. The grant carries the consent as `buildsBody`.
  `GrantedRequest.under` returns null for a built body.
- `SuccessfulResponse`, `RedirectNotFollowedResponse` and
  `UnsuccessfulResponse` take a `builtBody`, a `BuiltBody` (sha256, size
  and builder) naming the bytes sent: a 409 or a 3xx still came after they
  went. A builder version a rule names must build the same bytes from the
  same text, so a request that stopped partway still names what it sent.
- `TextCut` gains a required `start`: where the window really begins,
  which the reader may put one past the requested offset rather than split
  an escape from what it escapes. `TextCut.of` takes it and returns
  null unless 0 <= start <= totalChars, and the wire requires it.
- `ChangingRequests.fromJson` reads `path` as `{"template": …, "fills":
  {…}}` too, as `WebFetch.fromJson` does. A logged proposal still holds only
  the path it resolves to.
- `encodeBuildsBody`/`decodeBuildsBody`, for a rule that holds its consent
  whole.
- `is_web_address_vocabulary` ^0.4.5, whose `PathSegment` allows a set of
  characters rather than refusing a list, so a fill can't hold one that
  NFKC folds to `/`, `:` or `..`, nor a `?` or `#` that would cut off a
  query after its hole.

## 0.13.1

Adds, for r4's Word documents, two ways to fetch that only a grant made
for them can grant. Nothing existing changes, no enum or sealed type gains a
case, and a message that uses neither is written exactly as 0.13.0 wrote it.
A 0.13.0 reader refuses the new keys, so the programs that use them deploy
together.

- `ProposedRequest.fetchingToFile` asks the driver to save the body to a
  file named by its sha256. It keeps `BodyToKeep.none`, so a reader that
  ignores `keepTo` keeps nothing. Only `GrantedRequest.savingToFile` grants
  it, taking the flight rule's `SavesBodyToFile` (1 byte to 16 MiB), which
  the grant carries as `savesToFile`. The response is
  `SuccessfulResponse.savedToFile` with a `SavedFile`: sha256, size and the
  site's content type, never the bytes or a path.
- `ProposedRequest.readingWordText` and `WebFetch.readingWordText` ask for a
  `WordTextWindow` of a Word document's text: offset, most characters, the
  is_docx_module reader's version and, for paging, the sha256 an earlier
  window came from. It keeps `BodyToKeep.none`, so a reader that ignores
  `readAs` keeps nothing, whatever the site sends. Only
  `GrantedRequest.readingWordText` grants it, taking the rule's
  `ReadsWordText` (1 to 1,000,000 characters, and the one reader version it
  allows), which must cover the window. The response is
  `SuccessfulResponse.cutFromWordDocument`, with a `WordTextCut` (sha256 and
  the document's length) and the text, or no text when the document is no
  longer the one `cutFrom` names; or `SuccessfulResponse.cutTooLargeToRecord`
  when the window doesn't fit the logbook.
- `GrantedRequest.under` now returns null for either kind of request, so a
  flight director that knows nothing of them refuses them.
- `WebFetch.fromJson` also reads `path` as `{"template": …, "fills": {…}}`,
  for a tool that puts the model's file name into a path. Each fill is one
  `PathSegment` and the template is filled with `PathTemplate.fill`, both
  from is_web_address_vocabulary; any refusal refuses the whole fetch. The
  fetch holds and writes only the resolved path.
- `encodeSavesBodyToFile`/`decodeSavesBodyToFile` and
  `encodeReadsWordText`/`decodeReadsWordText`, for a rule that holds its
  consent whole.
- New types: `Sha256` and `DocxModuleVersion`, each with `parse`.
- On is_web_address_vocabulary ^0.4.3, which adds `PathSegment` and
  `PathTemplate`; its existing checks are unchanged.

## 0.13.0

On is_account_vocabulary ^0.2.0, which replaces is_sign_in_vocabulary:
"sign-in" is gone from this package, in the Dart API and on the wire.

- `ProposedRequest.signIn` and `WebFetch.signIn` are now `account`, an
  `Account`, and the JSON field `signIn` is now `account`. A message still
  writing `signIn` is refused as an unexpected key.
- `FollowRedirect.sendsSignIn` is now `goesAsAccount`.
- `WhyHopRefused.signInNotForOrigin` and `outsideSignInPins` are now
  `accountNotForOrigin` and `outsideAccountPins`, and are written on the
  wire by those names.
- A refused account reads `` `account` is not an account ``.

## 0.12.1

On checked_json ^0.7.6. `KeepsJsonFields.keepFrom` changes in three ways:

- It runs checked_json's `refuseDeepNestingWideObjectsAndTooManyValues`
  before `jsonDecode`, so a body nested too deep, with an object of more
  than 512 keys, or with more than 1,000,000 values is `BodyNotJson`. A site
  could choose keys whose hashes collide, and `jsonDecode` then costs as
  much as the keys of one object times each other: 131,072 such keys in a
  14 MB body took 42 s.
- A kept string has each lone surrogate and noncharacter replaced with
  U+FFFD. `jsonEncode` wrote a lone surrogate back as a `\u` escape, which
  checked_json refused, so a post's reading rule could not read the kept
  text.
- A kept whole number from 2^53 up to 1e21 in size doesn't fit, as
  infinity already didn't: checked_json can't read it back.

## 0.12.0

**Breaking:** on checked_json ^0.7.2, is_outcome_vocabulary ^0.5.0 and
is_web_address_vocabulary ^0.4.0, whose types this package's API holds.

- A JSON form read or written here refuses a whole number from 2^53 to
  1e21 in size, and text holding a lone surrogate or a noncharacter, as
  checked_json 0.7 does. A `RequestBody` holding such text is refused.
- Text from the site (a `TextBody`, a `CreatedId`, an
  `UnsuccessfulResponse`'s `refusedBecause`) holding such text is refused
  too when written as JSON, so the driver replaces each such character
  with U+FFFD before building one. This package changes no text itself.
- `CreationReadingRule.outcomeOf` reads a 2xx body checked_json refuses
  as unknown (`StoppedPartway`), never as a refusal, with the why `200
  with a body that is not JSON checked_json reads`. A body holding a
  number from 2^53 up, such as a 64-bit id sent as a number, is one.
- `JsonObject`s written here, such as `CreationReadingRule.toJson`'s, keep
  their keys sorted.
- `WebFetch` (a GET a tool asks for) and `ChangingRequests` (one or more
  requests that change something, none a GET) move here from
  is_flight_rules, with the same JSON. Each `fromJson` takes the
  `JsonValue` it reads and refuses with a `JsonFieldException` at that
  value's path, where is_flight_rules threw a `FormatException`.

## 0.11.0

**Breaking:** `OkField(okAt, reasonAt:)` is `OkField(okAt, reason:)`, where
`reason` is a `ReasonField(at, refusedWhen:)`. In JSON, `ok`'s
`"reasonAt": [...]` is `"reason": {"at": [...], "refusedWhen": [...]}`,
and a rule in the 0.10 shape is refused.

- A 2xx `false` at the `OkField`, with no id, is a refusal (`NothingRan`)
  only when its reason is one the `ReasonField` lists in `refusedWhen`.
  Any other reason, no reason, or no `ReasonField` at all is read as
  unknown (`StoppedPartway`), where 0.10 read every such `false` as a
  refusal. So a reason the site adds later, or one it documents as coming
  after part of the request ran (Slack's `internal_error`), never lets a
  retry post a message twice. This matches `refusingStatuses`: the rule
  lists what it is sure of, and the rest is unknown.
- A 2xx `false` beside an id stays `StoppedPartway` with the id kept,
  whatever its reason, and its `why` now says the reason.
- `refusedWhen` is always written, `[]` when empty, and required when
  read, as `refusingStatuses` is. An empty list still says where the
  reason is, so the outcome's `why` carries it.
- `SiteReason` is 1 to `CreationReadingRule.reasonLength` (200) UTF-16
  code units, built only by `parse`. A listed reason matches a body's
  whole reason exactly, never a cut one.

## 0.10.1

- `CreationReadingRule.outcomeOf` carries `whatWouldFixIt` (is_outcome_vocabulary
  0.4.0) into the outcome it combines, where it used to drop it. With one
  request it is passed through. With several, it is kept only when every
  request that created nothing or may have gives the same one. When they
  differ, or any gives none, it is null: no one fix would get the batch
  through. A request that created something doesn't count, and one whose
  response was read as refused or unknown gives none.

## 0.10.0

**Breaking:** every `decodeX` takes a checked_json `JsonValue` and nothing
else: `decodeGrantedRequest(entry.value('request'))` in place of
`decodeGrantedRequest(map['request'], 'entry.request')`. The wire is
unchanged.

- A refusal is a `JsonFieldException` (still a `FormatException`) whose
  path is the field's whole path from where the caller's read began, and
  whose message is `` `request.keeps.fields{0}` is not true or an object of
  fields ``. Messages change wording throughout.
- Inside a `jsonFields` rule, whose keys are the sender's, a refusal now
  names the field by its position (`keeps.fields{2}{0}`), where it named
  only the whole tree.
- An unread field is refused by checked_json's `strictly`, which counts
  the fields rather than naming them.
- A `WebResponse`'s `status` and a position in a path read by
  `decodeJsonPath` are read as checked_json reads an integer, so `200.0` is
  taken as `200`, as a web build would read it. `CreationReadingRule`
  already read its statuses and positions this way.
- `CreationReadingRule.fromJson` reads its paths with `decodeJsonPath`, and
  reads through the same boundary as every `decodeX`.
- As before, only a `FormatException` from below is turned into a
  refusal; a fault in the code (a `TypeError`, a `StateError`) escapes a
  decoder with its stack.

## 0.9.0

**Breaking:** `ResponseBody` gains a case, so every exhaustive switch on
it needs one more arm. The wire gains one body kind and one optional rule
field. No existing encoding changes.

- `BodyTooLargeToRecord`, wire `{"kind":"tooLargeToRecord"}`, read
  strictly. It means a 2xx body the driver received whole and left out so
  the outcome fits the logbook's limit on one write: the request ran, and
  its status, created id and redirects are kept. It takes the place of a
  `TextBody` or `BytesBody`, never a `BodyNotKept`. It is a `ResponseBody`
  directly, not a `BodyNotKept`, and carries nothing, not even the length.
  A single body over the driver's own size limit is still `StoppedPartway`,
  as before: that one was never received whole.
  `CreationReadingRule.outcomeOf` reads one as it reads any 2xx with no
  text kept: `StoppedPartway`, never `NothingRan`.
- `KeepsJsonFields(fields, keepsWhetherMorePages: true)` keeps whether an
  OData service's top object holds `@odata.nextLink`, and never the link.
  The kept object then always holds `KeepsJsonFields.morePagesName`
  (`@morePages`), true or false, so a reader can require it. No
  `JsonFieldName` can be that name, so no kept field can take its place.
  A link that isn't a string with text in it, and a list at the top (which
  can't say), are `BodyDoesNotFitFields` at the top. Without the flag
  nothing changes. On the wire it is `"morePages": true`, written only when
  set; `false` or `null` there is refused, so one rule has one encoding.
- Value equality (`==` and `hashCode`) on `KeepsWholeBody`,
  `KeepsJsonFields`, `JsonFieldsToKeep` and `KeptScalar`. Fields compare
  by name and what each keeps, nested too, whatever order they were built
  in. A rule read back from the wire equals the one written.

## 0.8.1

- Moves to `is_outcome_vocabulary` ^0.4.0, which only adds an optional
  `whatWouldFixIt` to `NothingRan` and `StoppedPartway`.
  `CreationReadingRule.outcomeOf` leaves it unset, so its outcomes write
  what 0.3 wrote. Nothing else changes.

## 0.8.0

Adds a rule a grant carries for reading what requests that create
something created. Nothing existing changes in the API or on the wire.

- `CreationReadingRule.of(refusingStatuses:, okField:, createdAt:)` and its
  `outcomeOf(List<Outcome<WebResponse>>)`, which folds the outcomes of
  requests sent in order into one `Outcome<List<CreatedId>>`. `Ran` when
  every request created an id. `NothingRan` only when none did and each was
  a refusal the rule names (a status in `refusingStatuses`, or a 2xx whose
  `OkField` holds `false` and names no id) or a request the driver never
  sent. Otherwise `StoppedPartway`, its `done` every id read and its `why`
  each request that created nothing: a 5xx, a timeout, a 4xx it doesn't
  name, a body that isn't JSON, a missing id, an `ok` that isn't a boolean,
  or a response after a redirect.
- `CreationReadingRule.keeps` is the `KeepsJsonFields` a grant for these
  requests keeps, derived from the rule's own paths, so the body read
  always holds every field the rule reads. `of` is null for paths one set
  of kept fields can't hold: empty, ending in a list position, two
  positions in a row, one path's keys beginning another's, or one field
  read as a list by one path and as an object by another.
- `RefusingStatus.parse` accepts only 400 to 499, so no rule can call a
  5xx a refusal.
- `OkField(okAt, reasonAt:)`: where a 2xx body says it refused, and where
  it says why. A reason is clipped to `CreationReadingRule.reasonLength`.
- The rule's JSON is `toJson` and `CreationReadingRule.fromJson(JsonValue)`,
  read strictly with checked_json: a refusal names the field by its path
  and never what it held.

## 0.7.0

Requires is_web_address_vocabulary ^0.3.0 and checked_json ^0.6.0, now a
direct dependency. Nothing changes in this package's API or on the wire, and
every refusal reads as before.

- is_web_address_vocabulary 0.3.0's decoders take a checked_json
  `JsonValue` and no field name. Each call here passes
  `JsonValue.parse(value)` and still reads through `_readAt`, so a refusal
  from one names this package's field (`request.origin: not readable`) and
  carries nothing from the refused value.
- An object is read with `JsonObject.parse`, which also refuses a value
  inside it that isn't JSON (a `DateTime`, `NaN`), by position.
- Version 0.7.0 rather than 0.6.1, so no build pinned to ^0.6.0 resolves
  onto web_address 0.3.0.

## 0.6.0

Breaking, in the API and on the wire: a granted request carries a
required `keeps` rule, so a 0.5 reader refuses one and a 0.6 reader
refuses one without it.

- A grant says what of a 2xx body comes back, carried whole like its
  redirect rule, so the model can't widen it: `GrantedRequest.under`
  takes a required `keeps:`, a `ResponseBodyRule`. `KeepsWholeBody` is
  what every grant did before. `KeepsJsonFields(fields)`, only for a
  request that keeps text, keeps only the named fields of a JSON body
  (an allowlist, applied inside objects and to each object of a list),
  so the pre-signed download links in a Microsoft Graph listing never
  reach the model. A name holding `@` can't be built, so no JSON
  annotation can be kept. A driver gives the body's bytes to
  `KeepsJsonFields.keepFrom`.
- A body the rule can't keep is a `BodyNotKept`, a new `ResponseBody`
  case: `BodyNotJson`, or `BodyDoesNotFitFields(at)`, where `at` is a
  `JsonPath` made only of the rule's names and list positions.
- On the wire, `keeps` is `{"rule": "wholeBody"}` or `{"rule":
  "jsonFields", "fields": {...}}`, each name holding `true` or its nested
  fields, sorted; a body not kept is `{"kind": "notJson"}` or `{"kind":
  "doesNotFitFields", "at": [...]}`.
- `RedirectNotFollowed` is a sealed class with two cases, so a reason
  decides whether a site is named: `HopRefused(why, to: site)`, where
  `why` is a `WhyHopRefused` and `to` is required, and `NoHop(why)`, where
  `why` is a `WhyNoHop` (`notAWebAddress`, `noLocation`). `WhyNotFollowed`
  is gone; the reasons keep their names, on the wire too.
- A reader refuses a reason that names a site without one
  (`notFollowed.to: missing`), and one that names none with one
  (`notFollowed: carries a field its reason does not`).
- `RedirectsTo.of` takes an `Iterable<HttpsOrigin>`, and its `sites` is a
  `Set<HttpsOrigin>`, so an http site can't be named; `of` is null only
  for an empty list. Requires is_web_address_vocabulary ^0.2.1.
- Requires is_sign_in_vocabulary ^0.1.4, whose `decodeSignIn` no longer
  repeats the value it refused in its message.
- Requires is_outcome_vocabulary ^0.3.0 (on checked_json ^0.6.0). Only
  the `Outcome` type is used here, as what a `CarriesOutWebRequests`
  returns, so nothing else changes.
- A reader refuses a `to` rule's empty list as `to: empty`, and a site
  that isn't https at its own position, as `to[i]: not https`, instead of
  one message naming both causes. It refuses the same input as before.

## 0.5.0

Breaking, in the API and on the wire.

- `RedirectsTo` follows its one hop to any of a non-empty set of https
  sites, such as a team site and a OneDrive: `RedirectsTo.of(sites)` takes
  an `Iterable<Origin>`, is null when it is empty or holds a site that
  isn't https, and holds two spellings of one site as one member. Its
  `to` is now `sites`. It is still not granted to a request whose own
  origin is among them.
- On the wire, a `to` rule's `to` is a list of sites, written sorted. A
  reader refuses an empty list, a site that isn't https, and one site
  named twice, in any spelling. A 0.4 reader refuses the list, and a 0.5
  reader a single site.
- `isLocalNetworkAddress` is now `isNotPublicAddress`, and
  `WhyNotFollowed.localNetworkAddress` is `notPublicAddress` (on the wire
  too): since 0.4.2 they cover documentation, multicast, reserved and
  unassigned ranges, which aren't local networks.

## 0.4.2

- `isLocalNetworkAddress` treats an IPv6 address as public only inside
  global unicast (2000::/3), so a range nobody listed is refused rather
  than allowed. Newly refused: IPv4-compatible `::a.b.c.d`, multicast
  `ff00::/8`, IETF protocol assignments `2001::/23` (Teredo among them),
  documentation `2001:db8::/32` and `3fff::/20`, and every other address
  outside 2000::/3. A 6to4 address (`2002::/16`) is judged by the IPv4
  address it carries, as `::ffff:` and well-known NAT64 already were.
- Newly refused IPv4: `192.0.0.0/24`, the documentation ranges
  (`192.0.2.0/24`, `198.51.100.0/24`, `203.0.113.0/24`), the 6to4 relay
  `192.88.99.0/24`, benchmarking `198.18.0.0/15`, multicast `224.0.0.0/4`
  and reserved `240.0.0.0/4`, broadcast included.

## 0.4.1

- A followed hop's `HopToFetch.uri` carries the host of `HopToFetch.site`,
  the site the rule judged, not the hop's own spelling of it. Since 0.4.0
  a hop to `https://2130706433` under a grant to `https://127.0.0.1` was
  judged as `127.0.0.1` but handed to the driver as `2130706433`, leaving
  the operating system's resolver to read that name its own way. It is now
  fetched as `https://127.0.0.1`. Path, query and port are unchanged.

## 0.4.0

Breaking: requires `is_web_address_vocabulary` ^0.2.0, whose `Origin`
keeps its host in the URL Standard's form and parses fewer addresses.

- Origins compare as sites. A `RedirectsTo` grant to `https://127.0.0.1`
  follows a hop to `https://2130706433`, and `[0:0::1]` equals `[::1]`.
- A hop whose site `Origin.parse` now refuses is not followed, answering
  `WhyNotFollowed.notAWebAddress`: a trailing-dot domain (a second
  spelling of the same machine), a non-ASCII domain (send its `xn--`
  form), a non-decimal port, an IPv6 zone.
- On the wire, an origin a 0.3 writer accepted and this version refuses
  (the same cases) makes the message unreadable here.

## 0.3.0

Breaking: a new `RedirectRule` case and a new `WhyNotFollowed` value, so an
exhaustive `switch` over either needs the new arm, and a 0.2 reader refuses
both on the wire.

- `RedirectsToAnyPublicSite` (`{"rule": "toAnyPublicSite"}`) follows up to
  `mostFollowed` (5) redirects to any http(s) site, query included, never
  with a sign-in: for a grant to any address. `GrantedRequest.under`
  returns null for it when the request has a sign-in, so its hops can't
  carry one. Like `RedirectsTo`, it refuses a hop carrying a fragment or
  credentials.
- Its hops never reach the local network, since there a remote site picks
  where the agent goes next. Only the driver knows the address a name
  resolves to, so before any byte reaches a hop's address it checks each
  resolved address with `isLocalNetworkAddress` and answers
  `WhyNotFollowed.localNetworkAddress` when none passes. The request
  itself, as opposed to a hop, is not checked: a grant to any address may
  reach the local network.
- `isLocalNetworkAddress(rawAddress)` is true for 0.0.0.0/8, 10.0.0.0/8,
  100.64.0.0/10, 127.0.0.0/8, 169.254.0.0/16, 172.16.0.0/12,
  192.168.0.0/16, ::, ::1, fe80::/10, fec0::/10, fc00::/7,
  64:ff9b:1::/48, any of the IPv4 ones written as ::ffff:a.b.c.d or
  through well-known NAT64 as 64:ff9b::a.b.c.d, and any address that
  isn't 4 or 16 bytes.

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
