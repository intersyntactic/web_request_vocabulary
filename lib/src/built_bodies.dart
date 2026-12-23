import 'web.dart';
import 'text_windows_and_saved_files.dart';

/// A release of a named program that a driver runs on a body: a builder
/// that turns a [RequestBody]'s text into the bytes sent, or a reader that
/// cuts a [TextWindow] from a fetched body. Its [name], such as
/// `is_docx_module.markdown_to_docx`, and the [version] that runs. A flight
/// rule names the release it consents to; the driver runs exactly that one.
final class ProgramRelease {
  const ProgramRelease._(this.name, this.version);

  /// The builder, or null unless [name] is lowercase words of letters,
  /// digits and `_`, each starting with a letter, joined by `.`, and
  /// [version] is `major.minor.patch` with no leading zero.
  static ProgramRelease? parse({
    required String name,
    required String version,
  }) => _name.hasMatch(name) && _version.hasMatch(version)
      ? ProgramRelease._(name, version)
      : null;

  static final _name = RegExp(
    r'^[a-z][a-z0-9_]{0,63}(\.[a-z][a-z0-9_]{0,63}){0,3}$',
  );
  static final _version = RegExp(
    r'^(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})$',
  );

  final String name;
  final String version;

  @override
  bool operator ==(Object other) =>
      other is ProgramRelease && other.name == name && other.version == version;

  @override
  int get hashCode => Object.hash(name, version);

  @override
  String toString() => '$name@$version';
}

/// A flight rule's consent to send a body built by [builder], as [sends],
/// with [method], from at most [mostSourceBytes] of text in UTF-8: what
/// [GrantedRequest.sendingBuiltBody] needs, and what the grant carries to
/// the driver. Every choice here is the rule's.
final class BuildsBody {
  const BuildsBody._(
    this.builder,
    this.sends,
    this.method,
    this.mostSourceBytes,
  );

  /// The most UTF-8 bytes of source text any rule may let one body hold.
  static const largestSource = 1024 * 1024;

  /// The consent, or null unless [mostSourceBytes] is 1 to [largestSource].
  static BuildsBody? of({
    required ProgramRelease builder,
    required ContentType sends,
    required ChangingMethod method,
    required int mostSourceBytes,
  }) => mostSourceBytes >= 1 && mostSourceBytes <= largestSource
      ? BuildsBody._(builder, sends, method, mostSourceBytes)
      : null;

  final ProgramRelease builder;
  final ContentType sends;
  final ChangingMethod method;
  final int mostSourceBytes;

  @override
  bool operator ==(Object other) =>
      other is BuildsBody &&
      other.builder == builder &&
      other.sends == sends &&
      other.method == method &&
      other.mostSourceBytes == mostSourceBytes;

  @override
  int get hashCode => Object.hash(builder, sends, method, mostSourceBytes);
}

/// The bytes a driver built and sent under [GrantedRequest.sendingBuiltBody]:
/// their [sha256], their [sizeInBytes], and the [builder] that built them.
final class BuiltBody {
  const BuiltBody._(this.sha256, this.sizeInBytes, this.builder);

  /// The built body, or null when [sizeInBytes] is negative.
  static BuiltBody? of({
    required Sha256 sha256,
    required int sizeInBytes,
    required ProgramRelease builder,
  }) => sizeInBytes >= 0 ? BuiltBody._(sha256, sizeInBytes, builder) : null;

  final Sha256 sha256;
  final int sizeInBytes;
  final ProgramRelease builder;
}
