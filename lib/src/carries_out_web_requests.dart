import 'package:is_action_outcome_vocabulary/is_action_outcome_vocabulary.dart';

import 'web.dart';

/// Reaches the world: carries out granted requests. Holds each sign-in's
/// secret and applies it, so the airlock decides a [ProposedRequest]
/// without ever seeing one.
///
/// A 2xx response's body comes back as [ProposedRequest.keep] asks:
/// [TextBody] for text, [BytesBody] for bytes, [NoBody] otherwise. A text
/// body that isn't UTF-8 is [StoppedPartway], never decoded loosely, and a
/// [TextBody] keeps a leading byte order mark (U+FEFF), as a file read
/// does. How large a body it keeps is the driver's to decide: one over that
/// is [StoppedPartway], since every byte kept is recorded. Both are
/// partway, not [NothingRan]: the request was already sent.
///
/// Which redirects it follows is the driver's, and it never sends a
/// sign-in's secret across to another origin; every hop it followed is
/// named, in order, in [WebResponse.redirects]. A hop on the request's own
/// origin that leaves its [GrantedRequest.grantedPathPrefix] is
/// [StoppedPartway], never followed, since the hops before it were sent.
abstract interface class CarriesOutWebRequests {
  Future<Outcome<WebResponse>> carryOutWebRequest(GrantedRequest request);
}
