/// Whether a program on is_web_address_vocabulary 0.1.x reads every origin
/// this package writes, and writes it back unchanged: what has to hold
/// while programs on old and new versions talk to each other.
///
/// The writer is whichever is_web_address_vocabulary this repo resolves.
/// Each input is read and written by it, and the string it writes is read
/// and written again by every old reader. Inputs are hand-picked spellings
/// plus seeded random IPv4 (decimal, hex, octal, short), IPv6 (compressed,
/// IPv4-mapped, uppercase) and domains (`xn--`, `_`, `-`), with ports.
///
/// Exits 1 when an old reader refuses or rewrites what the writer wrote, and
/// 2 when the harness fails to catch a refusal or rewrite it is shown.
///
/// Also counts inputs the old and new readers spell differently, such as
/// `https://127.1` (old) and `https://127.0.0.1` (new). Those are not
/// failures of reading, but an origin is compared with `==`, so a rule saved
/// in the old spelling stops matching: a grant stops allowing, and a rule
/// that refused by origin would stop refusing.
///
/// From this folder: `dart fetch_old_readers.dart`, `dart pub get`, then
/// `dart run bin/check.dart`.
library;

import 'dart:io';
import 'dart:math';

import 'package:address_0_1_0/is_web_address_vocabulary.dart' as v010;
import 'package:address_0_1_1/is_web_address_vocabulary.dart' as v011;
import 'package:address_0_1_2/is_web_address_vocabulary.dart' as v012;
import 'package:address_0_1_3/is_web_address_vocabulary.dart' as v013;
import 'package:address_0_1_4/is_web_address_vocabulary.dart' as v014;
import 'package:address_0_1_5/is_web_address_vocabulary.dart' as v015;
import 'package:is_web_address_vocabulary/is_web_address_vocabulary.dart'
    as writer;

/// An origin's wire string read and written by one version, or null when
/// that version refuses it.
typedef ReadBack = String? Function(String wire);

String? _readBack(Object? Function(Object?) decodeThenEncode, String wire) {
  try {
    return switch (decodeThenEncode(wire)) {
      final String written => written,
      _ => null,
    };
  } on Object {
    // Older readers let Uri's own throws, ArgumentError included, out of
    // decodeOrigin; any throw is a refusal here.
    return null;
  }
}

String? newReadBack(String wire) =>
    _readBack((json) => writer.encodeOrigin(writer.decodeOrigin(json)), wire);

final oldReadBacks = <String, ReadBack>{
  '0.1.0': (w) => _readBack((j) => v010.encodeOrigin(v010.decodeOrigin(j)), w),
  '0.1.1': (w) => _readBack((j) => v011.encodeOrigin(v011.decodeOrigin(j)), w),
  '0.1.2': (w) => _readBack((j) => v012.encodeOrigin(v012.decodeOrigin(j)), w),
  '0.1.3': (w) => _readBack((j) => v013.encodeOrigin(v013.decodeOrigin(j)), w),
  '0.1.4': (w) => _readBack((j) => v014.encodeOrigin(v014.decodeOrigin(j)), w),
  '0.1.5': (w) => _readBack((j) => v015.encodeOrigin(v015.decodeOrigin(j)), w),
};

const handPicked = [
  'https://example.com',
  'HTTPS://EXAMPLE.COM:443/',
  'http://example.com:80',
  'https://example.com:8443',
  'https://@example.com',
  'https://a_b.example',
  'https://-a-.example',
  'https://_',
  'https://xn--caf-dma.example',
  'https://XN--CAF-DMA.EXAMPLE',
  'https://%61.example',
  'https://localhost',
  'https://2130706433',
  'https://0x7f.1',
  'https://0177.0.0.1',
  'https://127.1',
  'https://1.2.3.4.',
  'https://0x',
  'https://a.0x',
  'https://0',
  'https://0.0.0.0',
  'https://255.255.255.255',
  'https://4294967295',
  'https://0xffffffff',
  'https://[::1]',
  'https://[0:0::1]',
  'https://[::]',
  'https://[0::0]',
  'https://[::ffff:7f00:1]',
  'https://[::ffff:127.0.0.1]',
  'https://[::127.0.0.1]',
  'https://[1::]',
  'https://[1:0:0:1:0:0:0:1]',
  'https://[1:0:0:0:1:0:0:1]',
  'https://[2001:DB8::1]',
  'https://[2001:0db8:0000:0000:0000:0000:0000:0001]',
  'https://[1:2:3:4:5:6:7:8]',
  'https://[1:2:3:4:5:6:7::]',
  'https://[::2:3:4:5:6:7:8]',
  'https://[1:0:3:4:5:6:7:8]',
  'https://[fe80::1]',
  'https://[64:ff9b::7f00:1]',
  'https://[::1]:8080',
  'http://[::1]:80',
  'https://example.com:1',
  'https://example.com:65535',
  'https://example.com:00443',
  'https://example.com:0080',
];

Iterable<String> randomSpellings(Random random) sync* {
  for (var i = 0; i < 4000; i++) {
    final n = random.nextInt(1 << 32);
    final bytes = [
      for (var shift = 24; shift >= 0; shift -= 8) n >> shift & 255,
    ];
    yield 'https://$n';
    yield 'https://0x${n.toRadixString(16)}';
    yield 'https://${bytes.join('.')}';
    yield 'https://${bytes[0]}.${n & 0xffffff}';
    yield 'https://0${bytes[0].toRadixString(8)}'
        '.0x${bytes[1].toRadixString(16)}.${n & 0xffff}';
  }
  for (var i = 0; i < 4000; i++) {
    // Zero pieces are likely, so compressed runs of every length come up.
    final pieces = [
      for (var p = 0; p < 8; p++)
        switch (random.nextInt(4)) {
          0 || 1 => 0,
          2 => random.nextInt(16),
          _ => random.nextInt(65536),
        },
    ];
    if (random.nextInt(5) == 0) pieces.setAll(0, [0, 0, 0, 0, 0, 0xffff]);
    final written = pieces
        .map((p) => p.toRadixString(16).padLeft(random.nextBool() ? 4 : 1, '0'))
        .join(':');
    yield 'https://[${random.nextBool() ? written.toUpperCase() : written}]';
    if (random.nextInt(3) == 0) {
      yield 'https://[$written]:${1 + random.nextInt(65535)}';
    }
  }
  const alphabet =
      'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_';
  String label() => String.fromCharCodes([
    for (var c = 0; c <= random.nextInt(10); c++)
      alphabet.codeUnitAt(random.nextInt(alphabet.length)),
  ]);
  for (var i = 0; i < 4000; i++) {
    final labels = [for (var l = 0; l <= random.nextInt(4); l++) label()];
    if (random.nextInt(4) == 0) labels.insert(0, 'xn--${labels.first}');
    final scheme = random.nextBool() ? 'http' : 'https';
    final port = random.nextInt(3) == 0 ? ':${random.nextInt(70000)}' : '';
    yield '$scheme://${labels.join('.')}$port';
  }
}

/// Whether the harness sees what it is meant to: an old reader refusing a
/// port out of range and a path, and rewriting an uncompressed IPv6.
bool harnessCatches() {
  final reader = oldReadBacks['0.1.5']!;
  return reader('https://example.com:99999') == null &&
      reader('https://a.example/b') == null &&
      reader('https://[0:0::1]') != newReadBack('https://[0:0::1]');
}

void main() {
  if (!harnessCatches()) {
    stderr.writeln('The harness missed a refusal or rewrite it was shown.');
    exit(2);
  }
  final wires = <String>{};
  final failures = <String>[];
  final spelledApart = <String, List<String>>{
    for (final version in oldReadBacks.keys) version: [],
  };
  for (final raw in [...handPicked, ...randomSpellings(Random(20261205))]) {
    final wire = newReadBack(raw);
    if (wire == null) continue;
    final isNew = wires.add(wire);
    for (final MapEntry(key: version, value: readBack)
        in oldReadBacks.entries) {
      if (isNew) {
        final back = readBack(wire);
        if (back == null) failures.add('$version refuses $wire');
        if (back != null && back != wire) {
          failures.add('$version rewrites $wire as $back');
        }
      }
      final oldSpelling = readBack(raw);
      if (oldSpelling != null && oldSpelling != wire) {
        spelledApart[version]!.add('$raw: old $oldSpelling, new $wire');
      }
    }
  }
  stdout.writeln(
    '${wires.length} distinct origins written, read by '
    '${oldReadBacks.keys.join(', ')}.',
  );
  for (final MapEntry(key: version, value: apart) in spelledApart.entries) {
    stdout.writeln(
      '$version spells ${apart.length} inputs differently from the writer '
      '(a rule saved in the old spelling stops matching), such as '
      '${apart.take(2).join('; ')}',
    );
  }
  if (failures.isEmpty) {
    stdout.writeln('ok: every old reader reads every origin back unchanged.');
    return;
  }
  failures.take(40).forEach(stderr.writeln);
  stderr.writeln('${failures.length} failures.');
  exit(1);
}
