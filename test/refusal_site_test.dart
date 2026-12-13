import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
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
      _check(node, node.methodName.name, node.argumentList.arguments, position);
    }
    super.visitMethodInvocation(node);
  }

  // Unresolved, `new JsonFieldException.at(...)` and `const ...` read the
  // class as an import prefix and `at` as the type.
  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    final type = node.constructorName.type;
    if (type.importPrefix?.name.lexeme == 'JsonFieldException' &&
        type.name.lexeme == 'at') {
      _check(node, 'at', node.argumentList.arguments, _wantedAt['at']!);
    }
    super.visitInstanceCreationExpression(node);
  }

  void _check(
    AstNode node,
    String name,
    List<AstNode> arguments,
    int position,
  ) {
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
        name != 'at' ||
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
}

/// Every `throw` in [source] that throws anything but a
/// `JsonFieldException.at(...)`, as its source text. readOrRefuse lets an
/// Error out with its stack, which is safe only while nothing in lib/ throws
/// one built from its input.
List<String> throwsOtherThanRefusals(String source) {
  final found = <String>[];
  _parse(source).accept(_ThrowFinder(found));
  return found;
}

final class _ThrowFinder extends RecursiveAstVisitor<void> {
  _ThrowFinder(this.found);

  final List<String> found;

  @override
  void visitThrowExpression(ThrowExpression node) {
    final isRefusal = switch (node.expression) {
      MethodInvocation(
        target: SimpleIdentifier(name: 'JsonFieldException'),
        methodName: SimpleIdentifier(name: 'at'),
      ) =>
        true,
      InstanceCreationExpression(
        constructorName: ConstructorName(
          type: NamedType(
            importPrefix: ImportPrefixReference(
              name: Token(lexeme: 'JsonFieldException'),
            ),
            name: Token(lexeme: 'at'),
          ),
        ),
      ) =>
        true,
      _ => false,
    };
    if (!isRefusal) found.add(node.toSource());
    super.visitThrowExpression(node);
  }
}

/// The public readers in [source], each top-level `decode*` function and
/// each `fromJson` constructor (as `Type.fromJson`), whose body is not
/// exactly a call to `readOrRefuse(json, ...)` or `parsedOrRefuse(json,
/// ...)`, the boundary that keeps an exception from below this package
/// from leaving a reader with its input.
///
/// Also every reader it examined, so a scan that found none can't pass.
({List<String> examined, List<String> outside}) decodersOutsideTheBoundary(
  String source,
) {
  final unit = _parse(source);
  final readers = <(String, FunctionBody)>[
    for (final declaration in unit.declarations)
      if (declaration is FunctionDeclaration &&
          declaration.name.lexeme.startsWith('decode'))
        (declaration.name.lexeme, declaration.functionExpression.body)
      else if (declaration is ClassDeclaration)
        for (final member
            in declaration.body.members.whereType<ConstructorDeclaration>())
          if (member.name?.lexeme == 'fromJson')
            ('${declaration.namePart.typeName.lexeme}.fromJson', member.body),
  ];
  return (
    examined: [for (final (name, _) in readers) name],
    outside: [
      for (final (name, body) in readers)
        if (!_readsThroughTheBoundary(body)) name,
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

/// Every Dart file under lib/, failing when wire.dart is not among them,
/// so a scan of lib/ can't pass on finding nothing.
List<File> _libFiles() {
  final files = [
    for (final f in Directory('lib').listSync(recursive: true))
      if (f is File && f.path.endsWith('.dart')) f,
  ];
  expect(
    files.map((f) => f.uri.pathSegments.last),
    containsAll([
      'wire.dart',
      'refusal_boundary.dart',
      'creation_reading.dart',
    ]),
    reason: 'a scan of lib/ that saw none of its files would pass on nothing',
  );
  return files;
}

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

  test('lib/ throws nothing but a JsonFieldException', () {
    expect([
      for (final file in _libFiles())
        ...throwsOtherThanRefusals(file.readAsStringSync()),
    ], isEmpty);
  });

  test('the throw finder knows a refusal from anything else', () {
    expect(
      throwsOtherThanRefusals(r'''
        f(JsonValue json) => throw JsonFieldException.at(json.path, 'a');
        g(JsonValue json) => throw new JsonFieldException.at(json.path, 'b');
        h(String raw) => throw ArgumentError.value(raw);
        i(String raw) => throw FormatException(raw);
        j() => throw StateError('x');
        k() { try {} on FormatException { rethrow; } }
      '''),
      [
        'throw ArgumentError.value(raw)',
        'throw FormatException(raw)',
        "throw StateError('x')",
      ],
    );
  });

  test('a refusal built with new or const is inspected too', () {
    expect(
      refusalArgumentsNotChosenByCode(r'''
        void bad(JsonValue json, String raw) {
          throw new JsonFieldException.at(json.path, raw);
        }
        void ok(JsonValue json) {
          throw new JsonFieldException.at(json.path, 'plain');
        }
      '''),
      ['new JsonFieldException.at(json.path, raw)'],
    );
  });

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
        class Rule {
          factory Rule.fromJson(JsonValue json) =>
              readOrRefuse(json, 'g', () => Rule._());
          factory Rule.other(JsonValue json) => Rule._();
        }
        class Loose {
          factory Loose.fromJson(JsonValue json) => Loose._();
        }
      ''');
    expect(examined, [
      'decodeA',
      'decodeB',
      'decodeC',
      'decodeD',
      'decodeE',
      'decodeF',
      'Rule.fromJson',
      'Loose.fromJson',
    ]);
    expect(outside, [
      'decodeB',
      'decodeC',
      'decodeD',
      'decodeE',
      'Loose.fromJson',
    ]);
  });

  test('every public reader in lib/ reads through the boundary', () {
    final examined = <String>[];
    final outside = <String>[];
    for (final file in _libFiles()) {
      final found = decodersOutsideTheBoundary(file.readAsStringSync());
      examined.addAll(found.examined);
      outside.addAll(found.outside);
    }
    expect(
      examined,
      unorderedEquals([
        'CreationReadingRule.fromJson',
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
      ]),
    );
    expect(outside, isEmpty);
  });
}
