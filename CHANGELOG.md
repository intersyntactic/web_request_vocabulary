# Changelog

## 0.1.0

- `Method`, `BodyToKeep`, `ProposedRequest`, `GrantedRequest`,
  `ResponseBody` (`NoBody`, `TextBody`, `BytesBody`), `RedirectedTo`,
  `WebResponse`, `isCredentialHeader` and `validatedHeaders`, with their
  encode / decode functions, moved unchanged from `is_effects` 0.20.0, JSON
  unchanged.
- `CarriesOutWebRequests`, the driver interface, moved from `is_effects`
  too. It no longer implements `CarriesOutActions`, which is being deleted.
