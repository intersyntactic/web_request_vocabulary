import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:test/test.dart';

/// The names of the declarations in [source] that build or tear off a
/// `FormatException`, one entry per site.
///
/// Read from the unresolved parse tree, so a comment or a string can't
/// count. A call (prefixed or not) and a `.new` tear-off hold the class
/// name as an identifier; `new` and `const` name it as a type. A `catch`
/// clause's `on FormatException` builds nothing.
List<String> formatExceptionBuilders(String source) {
  final found = <String>[];
  _parse(source).accept(_BuilderFinder(found));
  return found;
}

final class _BuilderFinder extends RecursiveAstVisitor<void> {
  _BuilderFinder(this.found);

  final List<String> found;

  void _record(AstNode node) =>
      found.add(switch (node.thisOrAncestorOfType<FunctionDeclaration>()) {
        final FunctionDeclaration f => f.name.lexeme,
        null => '<outside a function>',
      });

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    // A `catch` clause's type and a `[Name]` doc reference build nothing.
    final builds = switch (node.parent) {
      CommentReference() => false,
      NamedType() => false,
      _ => true,
    };
    if (node.name == 'FormatException' && builds) _record(node);
    super.visitSimpleIdentifier(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    final type = node.constructorName.type;
    // Unresolved, `const FormatException.x(...)` reads the class as an
    // import prefix, so the prefix is checked too.
    if (type.name.lexeme == 'FormatException' ||
        type.importPrefix?.name.lexeme == 'FormatException') {
      _record(node);
    }
    super.visitInstanceCreationExpression(node);
  }
}

/// [source] parsed, or a failure: a file that does not parse would
/// otherwise be scanned as if it held nothing.
CompilationUnit _parse(String source) =>
    parseString(content: source, throwIfDiagnostics: true).unit;

/// The checked_json calls that take a refusal's phrase as a `String`, and
/// that phrase's position among their positional arguments.
const _wantedAt = {'asParsed': 1, 'at': 1, 'parsed': 2, 'parsedOrNull': 2};

/// The boundary's functions, where the phrase may be `wanted.phrase`.
const _boundary = {'readOrRefuse', 'parsedOrRefuse'};

/// Whether [expression] is a plain string literal, adjacent pieces
/// included.
bool _isLiteral(AstNode argument) => switch (argument) {
  SimpleStringLiteral() => true,
  AdjacentStrings(:final strings) => strings.every(
    (s) => s is SimpleStringLiteral,
  ),
  _ => false,
};

/// Every call in [source] that hands a refusal a phrase that is not a
/// plain string literal, or a `JsonFieldException.at` whose path is not a
/// value's own (`x.path`, or the `where` a `decodedFields` read gives), as
/// its source text. Inside the boundary's own functions the phrase may be
/// its `wanted` parameter's `phrase`.
List<String> refusalArgumentsNotChosenByCode(String source) {
  final found = <String>[];
  _parse(source).accept(_WantedFinder(found));
  return found;
}

final class _WantedFinder extends RecursiveAstVisitor<void> {
  _WantedFinder(this.found);

  final List<String> found;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final position = _wantedAt[node.methodName.name];
    if (position != null) {
      final arguments = node.argumentList.arguments;
      final enclosing = node
          .thisOrAncestorOfType<FunctionDeclaration>()
          ?.name
          .lexeme;
      final ok =
          arguments.length > position &&
          (_isLiteral(arguments[position]) ||
              switch (arguments[position]) {
                PrefixedIdentifier(
                  prefix: SimpleIdentifier(name: 'wanted'),
                  identifier: SimpleIdentifier(name: 'phrase'),
                ) =>
                  _boundary.contains(enclosing),
                _ => false,
              });
      // The path a refusal names is a value's own, never one extended
      // with a key the code was handed.
      final pathOk =
          node.methodName.name != 'at' ||
          switch (arguments.firstOrNull) {
            PrefixedIdentifier(
              prefix: SimpleIdentifier(),
              identifier: SimpleIdentifier(name: 'path'),
            ) =>
              true,
            SimpleIdentifier(name: 'where') => true,
            _ => false,
          };
      if (!ok || !pathOk) found.add(node.toSource());
    }
    super.visitMethodInvocation(node);
  }
}

/// The public `decode*` functions in [source] whose body is not exactly a
/// call to `readOrRefuse(json, ...)` or `parsedOrRefuse(json, ...)`, the
/// boundary that keeps an exception from below this package from leaving a
/// decoder with its input.
///
/// Also every decoder it examined, so a scan that found none can't pass.
({List<String> examined, List<String> outside}) decodersOutsideTheBoundary(
  String source,
) {
  final decoders = [
    for (final declaration in _parse(
      source,
    ).declarations.whereType<FunctionDeclaration>())
      if (declaration.name.lexeme.startsWith('decode')) declaration,
  ];
  return (
    examined: [for (final d in decoders) d.name.lexeme],
    outside: [
      for (final d in decoders)
        if (!_readsThroughTheBoundary(d.functionExpression.body)) d.name.lexeme,
    ],
  );
}

bool _readsThroughTheBoundary(FunctionBody body) => switch (body) {
  ExpressionFunctionBody(
    expression: MethodInvocation(
      target: null,
      methodName: SimpleIdentifier(name: 'readOrRefuse' || 'parsedOrRefuse'),
      argumentList: ArgumentList(
        arguments: [SimpleIdentifier(name: 'json'), _, _],
      ),
    ),
  ) =>
    true,
  _ => false,
};

Iterable<File> _libFiles() =>
    Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'));

void main() {
  test('nothing in lib/ builds a FormatException', () {
    expect([
      for (final file in _libFiles())
        ...formatExceptionBuilders(file.readAsStringSync()),
    ], isEmpty);
  });

  test('the finder counts every way of building one, and no catch', () {
    expect(
      formatExceptionBuilders('''
        import 'dart:core' as core;
        f() => FormatException('a');
        g() => new FormatException('b');
        h() => const FormatException('c');
        var top = FormatException('d');
        final t = FormatException.new;
        p() => core.FormatException('e');
        pn() => new core.FormatException('e');
        pc() => const core.FormatException('e');
        // FormatException( in a comment
        final s = 'FormatException(';
        r() {
          try {} on FormatException {}
        }
        /// Not a [FormatException] site.
        v() => 1;
      '''),
      [
        'f',
        'g',
        'h',
        '<outside a function>',
        '<outside a function>',
        'p',
        'pn',
        'pc',
      ],
    );
  });

  test(
    'a phrase that is not a literal, or a path not a value\'s, is found',
    () {
      expect(
        refusalArgumentsNotChosenByCode(r'''
        T readOrRefuse<T>(JsonValue json, Kind wanted, T Function() read) =>
            throw JsonFieldException.at(json.path, wanted.phrase);
        T parsedOrRefuse<T>(JsonValue json, Kind wanted) =>
            json.asParsed(Origin.parse, wanted.phrase);
        void ok(JsonValue json, JsonValue site, RecordingJsonReader r) {
          json.asParsed(Origin.parse, 'two ' 'parts');
          JsonFieldException.at(json.path, 'plain');
          JsonFieldException.at(site.path, 'plain');
          JsonFieldException.at(where, 'plain');
          r.parsed('k', Origin.parse, 'plain');
          r.parsedOrNull('k', Origin.parse, 'plain');
        }
        void bad(JsonValue json, String raw, Kind wanted, RecordingJsonReader r) {
          json.asParsed(Origin.parse, raw);
          json.asParsed(Origin.parse, 'not $raw');
          json.asParsed(Origin.parse, wanted.phrase);
          JsonFieldException.at(json.path, raw);
          JsonFieldException.at(json.path);
          JsonFieldException.at(json.path.named(raw), 'plain');
          JsonFieldException.at(other, 'plain');
          r.parsed('k', Origin.parse, raw);
        }
      '''),
        unorderedEquals([
          'json.asParsed(Origin.parse, raw)',
          "json.asParsed(Origin.parse, 'not \$raw')",
          'json.asParsed(Origin.parse, wanted.phrase)',
          'JsonFieldException.at(json.path, raw)',
          'JsonFieldException.at(json.path)',
          "JsonFieldException.at(json.path.named(raw), 'plain')",
          "JsonFieldException.at(other, 'plain')",
          "r.parsed('k', Origin.parse, raw)",
        ]),
      );
    },
  );

  test('every refusal in lib/ is handed a value\'s path and a literal '
      'phrase', () {
    expect([
      for (final file in _libFiles())
        ...refusalArgumentsNotChosenByCode(file.readAsStringSync()),
    ], isEmpty);
  });

  test('a decoder outside the boundary is found', () {
    final (:examined, :outside) = decodersOutsideTheBoundary('''
        Origin decodeA(JsonValue json) =>
            parsedOrRefuse(json, Origin.parse, 'a');
        Origin decodeB(JsonValue json) => json.asParsed(Origin.parse, 'b');
        Origin decodeC(JsonValue json) {
          return readOrRefuse(json, 'c', () => 1);
        }
        Origin decodeD(JsonValue json) =>
            readOrRefuse(other, 'd', () => 1);
        Origin decodeE(JsonValue json) =>
            x.readOrRefuse(json, 'e', () => 1);
        Origin decodeF(JsonValue json) => readOrRefuse(json, 'f', () => 1);
        Object? encodeA(Origin o) => o;
      ''');
    expect(examined, [
      'decodeA',
      'decodeB',
      'decodeC',
      'decodeD',
      'decodeE',
      'decodeF',
    ]);
    expect(outside, ['decodeB', 'decodeC', 'decodeD', 'decodeE']);
  });

  test('every decoder in wire.dart reads through the boundary', () {
    final (:examined, :outside) = decodersOutsideTheBoundary(
      File('lib/src/wire.dart').readAsStringSync(),
    );
    expect(examined, [
      'decodeMethod',
      'decodeContentType',
      'decodeRequestBody',
      'decodeProposedRequest',
      'decodeGrantedRequest',
      'decodeRedirectRule',
      'decodeBodyToKeep',
      'decodeResponseBodyRule',
      'decodeJsonPath',
      'decodeResponseBody',
      'decodeWebResponse',
      'decodeRedirectNotFollowed',
    ]);
    expect(outside, isEmpty);
  });
}
