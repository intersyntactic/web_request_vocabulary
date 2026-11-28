# Changelog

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
