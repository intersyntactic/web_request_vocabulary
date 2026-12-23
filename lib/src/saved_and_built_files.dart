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

// Sending a built file

/// A flight rule's consent to send a [BuiltFile] of at most [mostBytes]:
/// what [GrantedRequest.sendingBuiltFile] needs, and what the grant carries
/// to the driver.
final class SendsBuiltFile {
  const SendsBuiltFile._(this.mostBytes);

  /// The most bytes any rule may let a driver send from one built file.
  static const largestCap = 16 * 1024 * 1024;

  /// Consent to send up to [mostBytes], or null unless it is 1 to
  /// [largestCap].
  static SendsBuiltFile? upTo(int mostBytes) =>
      mostBytes >= 1 && mostBytes <= largestCap
      ? SendsBuiltFile._(mostBytes)
      : null;

  final int mostBytes;

  @override
  bool operator ==(Object other) =>
      other is SendsBuiltFile && other.mostBytes == mostBytes;

  @override
  int get hashCode => mostBytes.hashCode;
}
