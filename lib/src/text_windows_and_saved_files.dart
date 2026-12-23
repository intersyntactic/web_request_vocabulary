import 'built_bodies.dart';
import 'web.dart';

/// A sha256 digest written as 64 lowercase hexadecimal characters.
final class Sha256 {
  const Sha256._(this.hex);

  /// [raw] as a digest, or null unless it is exactly 64 characters of
  /// `0-9` and `a-f`.
  static Sha256? parse(String raw) =>
      _lowercaseHex.hasMatch(raw) ? Sha256._(raw) : null;

  static final _lowercaseHex = RegExp(r'^[0-9a-f]{64}$');

  final String hex;

  @override
  bool operator ==(Object other) => other is Sha256 && other.hex == hex;

  @override
  int get hashCode => hex.hashCode;

  @override
  String toString() => hex;
}

// Saving a fetched body to a file

/// Where a [ProposedRequest.fetchingToFile] asks its body to go: a file
/// named by the body's sha256. The response names it with a [SavedFile],
/// and never holds the bytes or where the file is.
final class FileByHash {
  const FileByHash();

  @override
  bool operator ==(Object other) => other is FileByHash;

  @override
  int get hashCode => (FileByHash).hashCode;
}

/// A flight rule's consent to save a fetched body to a file, up to
/// [mostBytes]: what [GrantedRequest.savingToFile] needs, and what the
/// grant carries to the driver.
final class SavesBodyToFile {
  const SavesBodyToFile._(this.mostBytes);

  /// The most bytes any rule may let a driver save for one request.
  static const largestCap = 16 * 1024 * 1024;

  /// Consent to save up to [mostBytes], or null unless it is 1 to
  /// [largestCap].
  static SavesBodyToFile? upTo(int mostBytes) =>
      mostBytes >= 1 && mostBytes <= largestCap
      ? SavesBodyToFile._(mostBytes)
      : null;

  final int mostBytes;

  @override
  bool operator ==(Object other) =>
      other is SavesBodyToFile && other.mostBytes == mostBytes;

  @override
  int get hashCode => mostBytes.hashCode;
}

/// The file a granted [ProposedRequest.fetchingToFile] saved: the body's
/// [sha256], its [sizeInBytes], and the [contentType] the site gave it,
/// null when the site gave none or one that isn't a media type.
final class SavedFile {
  const SavedFile._(this.sha256, this.sizeInBytes, this.contentType);

  /// The file, or null when [sizeInBytes] is negative or over
  /// [SavesBodyToFile.largestCap].
  static SavedFile? of({
    required Sha256 sha256,
    required int sizeInBytes,
    ContentType? contentType,
  }) => sizeInBytes >= 0 && sizeInBytes <= SavesBodyToFile.largestCap
      ? SavedFile._(sha256, sizeInBytes, contentType)
      : null;

  final Sha256 sha256;
  final int sizeInBytes;
  final ContentType? contentType;
}

// Reading a window of a body's text

/// Which text of a fetched body to keep: up to [maxChars] characters from
/// [offset], read by [reader] alone. With [cutFrom], the sha256 an earlier
/// window reported, no text is kept when the body fetched now is a
/// different one.
final class TextWindow {
  const TextWindow._(this.offset, this.maxChars, this.reader, this.cutFrom);

  /// The window, or null when [offset] is negative or [maxChars] is below 1.
  static TextWindow? of({
    required int offset,
    required int maxChars,
    required ProgramRelease reader,
    Sha256? cutFrom,
  }) => offset >= 0 && maxChars >= 1
      ? TextWindow._(offset, maxChars, reader, cutFrom)
      : null;

  final int offset;
  final int maxChars;
  final ProgramRelease reader;
  final Sha256? cutFrom;
}

/// A flight rule's consent to keep a window of a fetched body's text, of
/// at most [mostChars], read by [reader] alone: what
/// [GrantedRequest.readingText] needs, and what the grant carries to the
/// driver.
final class ReadsText {
  const ReadsText._(this.mostChars, this.reader);

  /// The most characters any rule may let one window keep.
  static const largestCap = 1000000;

  /// Consent to keep windows of up to [mostChars], read by [reader], or null
  /// unless [mostChars] is 1 to [largestCap].
  static ReadsText? upTo(int mostChars, {required ProgramRelease reader}) =>
      mostChars >= 1 && mostChars <= largestCap
      ? ReadsText._(mostChars, reader)
      : null;

  final int mostChars;
  final ProgramRelease reader;

  /// Whether [window] is one this consent covers: no wider, and read by the
  /// same reader.
  bool covers(TextWindow window) =>
      window.maxChars <= mostChars && window.reader == reader;

  @override
  bool operator ==(Object other) =>
      other is ReadsText &&
      other.mostChars == mostChars &&
      other.reader == reader;

  @override
  int get hashCode => Object.hash(mostChars, reader);
}

/// What a window was cut from: the fetched bytes' [sha256] and how many
/// characters of text the whole body holds, [totalChars]; and where
/// the window really starts, [start], which the reader may put one past the
/// requested offset rather than split an escape from what it escapes.
final class TextCut {
  const TextCut._(this.sha256, this.totalChars, this.start);

  /// The cut, or null unless 0 <= [start] <= [totalChars].
  static TextCut? of({
    required Sha256 sha256,
    required int totalChars,
    required int start,
  }) => start >= 0 && start <= totalChars
      ? TextCut._(sha256, totalChars, start)
      : null;

  final Sha256 sha256;
  final int totalChars;

  /// The position of the window's first character in the body's text:
  /// the next window starts at [start] plus the kept text's length.
  final int start;
}
