# is_web_request_vocabulary

A web request, from proposal to response.

- `ProposedRequest` is a request as a tool or the model proposes it, to an
  `Origin`. It carries no grant, and its headers are never a credential,
  which is the sign-in's to add (`validatedHeaders`).
- `GrantedRequest` is one the airlock granted under a `PathPrefix`, made
  only by `GrantedRequest.under`, which refuses a prefix that doesn't cover
  the path.
- `WebResponse` is the site's answer: its status, what the destination
  created or why it refused, the body as `BodyToKeep` asked, and every
  redirect followed, as a `RedirectedTo` with no query or credentials.
- `CarriesOutWebRequests` is the driver interface that carries out a
  `GrantedRequest` and returns an `Outcome<WebResponse>`.

`encodeX` / `decodeX` carry each as JSON. A decode throws a
`FormatException` naming the field. A proposal read back that claims a
grant is refused.

It holds types and does nothing. It depends only on other vocabularies
(`is_action_outcome_vocabulary`, `is_sign_in_vocabulary`,
`is_web_address_vocabulary`) and on `dart:core`, `dart:convert` and
`dart:typed_data`.
