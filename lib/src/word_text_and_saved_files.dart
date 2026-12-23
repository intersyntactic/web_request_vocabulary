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

/// A release of is_docx_module, `major.minor.patch`, naming the reader that
/// cuts a [WordTextWindow] or the writer that builds a
/// [RequestBody.wordDocument].
final class DocxModuleVersion {
  const DocxModuleVersion._(this.value);

  /// [raw] as a version, or null unless it is three whole numbers joined by
  /// dots, none with a leading zero.
  static DocxModuleVersion? parse(String raw) =>
      _version.hasMatch(raw) ? DocxModuleVersion._(raw) : null;

  static final _version = RegExp(
    r'^(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})$',
  );

  final String value;

  @override
  bool operator ==(Object other) =>
      other is DocxModuleVersion && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => value;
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

// Reading a Word document's text

/// Which text of a fetched Word document to keep: up to [maxChars]
/// characters from [offset], cut by the reader of [readerVersion]. With
/// [cutFrom], the sha256 an earlier window reported, no text is kept when
/// the document fetched now is a different one.
final class WordTextWindow {
  const WordTextWindow._(
    this.offset,
    this.maxChars,
    this.readerVersion,
    this.cutFrom,
  );

  /// The window, or null when [offset] is negative or [maxChars] is below 1.
  static WordTextWindow? of({
    required int offset,
    required int maxChars,
    required DocxModuleVersion readerVersion,
    Sha256? cutFrom,
  }) => offset >= 0 && maxChars >= 1
      ? WordTextWindow._(offset, maxChars, readerVersion, cutFrom)
      : null;

  final int offset;
  final int maxChars;
  final DocxModuleVersion readerVersion;
  final Sha256? cutFrom;
}

/// A flight rule's consent to keep a window of a fetched Word document's
/// text, of at most [mostChars], cut by the reader of [readerVersion] alone:
/// what [GrantedRequest.readingWordText] needs, and what the grant carries
/// to the driver.
final class ReadsWordText {
  const ReadsWordText._(this.mostChars, this.readerVersion);

  /// The most characters any rule may let one window keep.
  static const largestCap = 1000000;

  /// Consent to keep windows of up to [mostChars], cut by [readerVersion],
  /// or null unless [mostChars] is 1 to [largestCap].
  static ReadsWordText? upTo(
    int mostChars, {
    required DocxModuleVersion readerVersion,
  }) => mostChars >= 1 && mostChars <= largestCap
      ? ReadsWordText._(mostChars, readerVersion)
      : null;

  final int mostChars;
  final DocxModuleVersion readerVersion;

  /// Whether [window] is one this consent covers: no wider, and cut by the
  /// same reader.
  bool covers(WordTextWindow window) =>
      window.maxChars <= mostChars && window.readerVersion == readerVersion;

  @override
  bool operator ==(Object other) =>
      other is ReadsWordText &&
      other.mostChars == mostChars &&
      other.readerVersion == readerVersion;

  @override
  int get hashCode => Object.hash(mostChars, readerVersion);
}

/// What a window was cut from: the fetched bytes' [sha256] and how many
/// characters of text the whole document holds, [totalChars]; and where
/// the window really starts, [start], which the reader may put one past the
/// requested offset rather than split an escape from what it escapes.
final class WordTextCut {
  const WordTextCut._(this.sha256, this.totalChars, this.start);

  /// The cut, or null unless 0 <= [start] <= [totalChars].
  static WordTextCut? of({
    required Sha256 sha256,
    required int totalChars,
    required int start,
  }) => start >= 0 && start <= totalChars
      ? WordTextCut._(sha256, totalChars, start)
      : null;

  final Sha256 sha256;
  final int totalChars;

  /// The position of the window's first character in the document's text:
  /// the next window starts at [start] plus the kept text's length.
  final int start;
}

// Building a Word document to send

/// A flight rule's consent to build a Word document from a request's
/// Markdown with the writer of [writerVersion] alone, and send it: what
/// [GrantedRequest.puttingWordDocument] needs, and what the grant carries
/// to the driver.
final class BuildsWordDocument {
  const BuildsWordDocument.by({required this.writerVersion});

  final DocxModuleVersion writerVersion;

  /// Whether [body] is one this consent covers: built from Markdown by the
  /// same writer.
  bool covers(RequestBody body) => body.builtAs?.writerVersion == writerVersion;

  @override
  bool operator ==(Object other) =>
      other is BuildsWordDocument && other.writerVersion == writerVersion;

  @override
  int get hashCode => writerVersion.hashCode;
}

/// The Word document a granted [GrantedRequest.puttingWordDocument] built
/// and sent: its bytes' [sha256], their [sizeInBytes], and the
/// [writerVersion] that wrote them.
final class BuiltWordDocument {
  const BuiltWordDocument._(this.sha256, this.sizeInBytes, this.writerVersion);

  /// The document, or null when [sizeInBytes] is negative.
  static BuiltWordDocument? of({
    required Sha256 sha256,
    required int sizeInBytes,
    required DocxModuleVersion writerVersion,
  }) => sizeInBytes >= 0
      ? BuiltWordDocument._(sha256, sizeInBytes, writerVersion)
      : null;

  final Sha256 sha256;
  final int sizeInBytes;
  final DocxModuleVersion writerVersion;
}
