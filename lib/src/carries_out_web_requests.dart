import 'package:is_outcome_vocabulary/is_outcome_vocabulary.dart';

import 'web.dart';
import 'word_text_and_saved_files.dart';

/// Reaches the world: carries out granted requests. Holds each account's
/// secret and applies it, so the airlock decides a [ProposedRequest]
/// without ever seeing one.
///
/// It sends no header of the caller's but the body's content type, and
/// sets `host` from the request's address and `authorization` from its
/// account itself.
///
/// Under [KeepsWholeBody], a [SuccessfulResponse]'s body comes back as
/// [ProposedRequest.keep] asks: [TextBody] for text, [BytesBody] for bytes,
/// [NoBody] otherwise. Under [KeepsJsonFields] it never does: see below.
/// A text body that isn't UTF-8 is [StoppedPartway], never decoded loosely, and a
/// [TextBody] keeps a leading byte order mark (U+FEFF), as a file read
/// does. How large a body it keeps is the driver's to decide: one over that
/// is [StoppedPartway], since every byte kept is recorded. Both are
/// partway, not [NothingRan]: the request was already sent.
///
/// Under [KeepsJsonFields], a 2xx body's bytes, within that same size,
/// go to [KeepsJsonFields.keepFrom], and its result is the body: a
/// [TextBody] of the named fields (and `@morePages` when the rule
/// [KeepsJsonFields.keepsWhetherMorePages]), or a [BodyNotKept], which
/// takes the place of the text rules above (bytes that aren't UTF-8 are
/// [BodyNotJson], not [StoppedPartway]). The body as sent is never kept,
/// logged or decoded loosely instead.
///
/// Two limits, and they differ. A single body over the driver's own size
/// limit is never received whole, so it is [StoppedPartway], as above. A
/// body within it, received whole, may still not fit: when the outcome as
/// a whole would be too large for the logbook to record in one write, the
/// driver may put a [BodyTooLargeToRecord] in place of a [TextBody] or a
/// [BytesBody], and keeps every status, created id and redirect. That is
/// not [StoppedPartway]: the request ran. A [BodyNotKept] is never
/// swapped: it is already small, and it says why the body isn't there.
///
/// Under [GrantedRequest.savesToFile], it saves the 2xx body to a file
/// named by the body's sha256 and answers with
/// [SuccessfulResponse.savedToFile], never with the bytes or the file's
/// place. It stops at [SavesBodyToFile.mostBytes] or its own limit,
/// whichever is smaller, and a body past either, or one its store has no
/// room for, is [StoppedPartway]. It saves a file under that grant alone,
/// never because [ProposedRequest.keepTo] asks.
///
/// Under [GrantedRequest.readsWordText], in place of what
/// [ProposedRequest.keep] asks, it hands the 2xx body to the reader
/// [ReadsWordText.readerVersion] names, and answers with
/// [SuccessfulResponse.cutFromWordDocument]: the body's sha256, the
/// document's length in characters, where the window starts, and at most
/// [WordTextWindow.maxChars] characters from there, refusing a longer answer
/// from the reader. [WordTextCut.start] is the reader's, and the driver
/// checks it is [WordTextWindow.offset] or one past it, or the length when
/// the offset is past the end. When [WordTextWindow.cutFrom] names a different sha256 it
/// keeps no text, and a window too large to record is
/// [SuccessfulResponse.cutTooLargeToRecord]. A reader that refuses, fails
/// or isn't there is [StoppedPartway]. It reads a document under that grant
/// alone.
///
/// Under [GrantedRequest.buildsWordDocument], it parses the body's
/// Markdown with the writer [BuildsWordDocument.writerVersion] names,
/// builds the .docx and sends those bytes as [ContentType.wordDocument],
/// never [RequestBody.text] itself; it sends a body with a
/// [RequestBody.builtAs] under that grant alone. Markdown the writer
/// refuses, or a writer that fails or isn't there, is [NothingRan]: no byte
/// was sent. Every [WebResponse] to it carries a [BuiltWordDocument] naming
/// the bytes sent, and a 2xx body goes to the grant's [KeepsJsonFields] as
/// any other. A [StoppedPartway] after sending carries none, so a writer
/// version a rule names must build the same bytes from the same Markdown
/// (no clock, no random ids), for the logged request to still name them.
///
/// It follows a redirect only when [GrantedRequest.decide], given the count
/// it has followed, returns a [FollowRedirect]. It fetches the hop's
/// [FollowRedirect.fetch], with the account only when
/// [FollowRedirect.goesAsAccount]. An account's own limits, the origins and
/// paths its secret may go to, bound only a hop that carries it; a hop that
/// doesn't is bounded by the rule alone, so an account never has to list a
/// site its secret is not sent to. It never writes the hop's whole address
/// down: every hop it followed is named, in order, by its site
/// ([HopToFetch.site]) in [WebResponse.redirects]. A 3xx it does not follow
/// is the response: a [RedirectNotFollowedResponse] carrying that status and
/// the driver's [RedirectNotFollowed], the rule's own when the rule refused
/// the hop: a [HopRefused] when the 3xx named a web address, a [NoHop] when
/// it named none. Where a hop pointed is only ever recorded as its site. When a hop it
/// did follow fails (dropped, timed out), the outcome is [StoppedPartway]
/// with no `done`: no [WebResponse] case is a 3xx that was followed, and
/// since only a GET follows, nothing done at the origin is left unknown.
///
/// A hop that [FollowRedirect.goesAsAccount] says goes without the account
/// is answered by a site that isn't the account's API, whether or not the
/// request has an account. An [UnsuccessfulResponse] from it carries no
/// [UnsuccessfulResponse.refusedBecause], and the driver writes its error
/// body nowhere else: that hop's address is its permission, and a site's
/// error can repeat the address it was asked for. A [SuccessfulResponse]
/// from it carries no [SuccessfulResponse.created], since where a reply
/// names what was created is the account's API's own format, and a
/// downloaded file that happens to match it created nothing.
abstract interface class CarriesOutWebRequests {
  Future<Outcome<WebResponse>> carryOutWebRequest(GrantedRequest request);
}
