/// Puts every published is_web_address_vocabulary 0.1.x beside the others
/// under `old_readers/`, each renamed `address_0_1_<patch>`, so one program
/// can import them all at once. Pub resolves one version per package name,
/// so each old reader needs a name of its own.
///
/// Run from this folder, before `dart pub get`:
///
///     dart fetch_old_readers.dart
library;

import 'dart:io';

/// Every 0.1.x on pub.dev. bin/check.dart imports each one by name.
const oldVersions = ['0.1.0', '0.1.1', '0.1.2', '0.1.3', '0.1.4', '0.1.5'];

const _package = 'is_web_address_vocabulary';

Future<void> main() async {
  final home = Platform.environment['HOME'] ?? '';
  final cache = Platform.environment['PUB_CACHE'] ?? '$home/.pub-cache';
  for (final version in oldVersions) {
    final added = await Process.run('dart', [
      'pub',
      'cache',
      'add',
      _package,
      '--version',
      version,
    ]);
    if (added.exitCode != 0) {
      stderr.write(added.stderr);
      exit(added.exitCode);
    }
    final name = 'address_${version.replaceAll('.', '_')}';
    final into = Directory('old_readers/$name');
    if (into.existsSync()) into.deleteSync(recursive: true);
    await _copy(
      Directory('$cache/hosted/pub.dev/$_package-$version/lib'),
      Directory('${into.path}/lib'),
    );
    File('${into.path}/pubspec.yaml')
        .writeAsStringSync('name: $name\nenvironment:\n  sdk: ^3.0.0\n');
    stdout.writeln('$_package $version as $name');
  }
}

Future<void> _copy(Directory from, Directory to) async {
  await for (final entity in from.list(recursive: true)) {
    if (entity is! File) continue;
    final target = File(
      '${to.path}/${entity.path.substring(from.path.length + 1)}',
    );
    target.parent.createSync(recursive: true);
    entity.copySync(target.path);
  }
}
