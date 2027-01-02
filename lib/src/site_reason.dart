/// A site's code word for why it didn't do what was asked, as Slack's
/// `internal_error` or Graph's `itemNotFound`: 1 to [mostCharacters] ASCII
/// letters, digits, `_`, `.` or `-`.
///
/// A site can answer with anything it was sent, and a reason is kept in the
/// logbook. An approval button's secret is 64 characters, so a whole one is
/// never a reason. A longer text is no reason at all, never cut to fit: a
/// cut one would hold part of what it was cut from. This says nothing of a
/// response body that is kept, which holds what the site sent.
final class SiteReason implements Comparable<SiteReason> {
  const SiteReason._(this.text);

  static const mostCharacters = 48;

  static final _codeWord = RegExp('^[A-Za-z0-9_.-]{1,$mostCharacters}\$');

  /// [text] as a site's reason, or null when it is not such a code word.
  static SiteReason? parse(String text) =>
      _codeWord.hasMatch(text) ? SiteReason._(text) : null;

  final String text;

  @override
  int compareTo(SiteReason other) => text.compareTo(other.text);

  @override
  bool operator ==(Object other) => other is SiteReason && other.text == text;

  @override
  int get hashCode => text.hashCode;

  @override
  String toString() => text;
}
