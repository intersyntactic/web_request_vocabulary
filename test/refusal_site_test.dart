import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:test/test.dart';

/// The exceptions a refusal can be built as: `FormatException`, and
/// wire.dart's own `_Refusal`, which extends it.
const _refusalTypes = {'FormatException', '_Refusal'};

/// Every place [source] builds or tears off a `FormatException` or a
/// `_Refusal`, as the name of the function declaration it sits in ('' at
/// top level).
///
/// Read from the parse tree, so a comment or a string can't count, and a
/// call, `new`, `const` and a `.new` tear-off all do. A `catch` clause's
/// `on FormatException`, an `extends FormatException` and the `_Refusal`
/// constructor's own declaration build nothing and aren't counted.
List<String> formatExceptionSites(String source) {
  final sites = _Sites();
  parseString(content: source, throwIfDiagnostics: false).unit.accept(sites);
  return sites.found;
}

class _Sites extends RecursiveAstVisitor<void> {
  final found = <String>[];

  void _record(AstNode node) => found.add(
    node.thisOrAncestorOfType<FunctionDeclaration>()?.name.lexeme ?? '',
  );

  @override
  void visitMethodInvocation(MethodInvocation node) {
    // A call `FormatException(...)`, prefixed or not, parses unresolved as
    // an invocation of that name.
    if (_refusalTypes.contains(node.methodName.name)) _record(node);
    super.visitMethodInvocation(node);
  }

  @override
  void visitPrefixedIdentifier(PrefixedIdentifier node) {
    // A tear-off `FormatException.new` parses unresolved as this.
    if (_refusalTypes.contains(node.prefix.name) &&
        node.identifier.name == 'new') {
      _record(node);
    }
    super.visitPrefixedIdentifier(node);
  }

  @override
  void visitPropertyAccess(PropertyAccess node) {
    // A prefixed tear-off `core.FormatException.new` parses unresolved as
    // `.new` on the identifier `core.FormatException`.
    if (node.target case PrefixedIdentifier(:final identifier)
        when _refusalTypes.contains(identifier.name) &&
            node.propertyName.name == 'new') {
      _record(node);
    }
    super.visitPropertyAccess(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    // `new` and `const` name the class as a type, not an identifier.
    if (_refusalTypes.contains(node.constructorName.type.name.lexeme)) {
      _record(node);
    }
    super.visitInstanceCreationExpression(node);
  }
}

/// Counts the calls to `_refused`.
class _RefusedCalls extends RecursiveAstVisitor<void> {
  var count = 0;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.methodName.name == '_refused') count++;
    super.visitMethodInvocation(node);
  }
}

/// Whether [body] is `=> _readAt(…)` and nothing else.
bool _isReadAtCall(FunctionBody body) => switch (body) {
  ExpressionFunctionBody(
    expression: MethodInvocation(methodName: SimpleIdentifier(name: '_readAt')),
  ) =>
    true,
  _ => false,
};

/// Each public `decode…` function in [source] whose whole body is not one
/// `_readAt(…)` call, by name.
List<String> decodersOutsideTheBoundary(String source) => [
  for (final declaration in parseString(
    content: source,
    throwIfDiagnostics: false,
  ).unit.declarations.whereType<FunctionDeclaration>())
    if (declaration.name.lexeme.startsWith('decode') &&
        !_isReadAtCall(declaration.functionExpression.body))
      declaration.name.lexeme,
];

/// Every way [source] could put a value into a refusal's message: an
/// interpolation of anything but the field path (`field`) or a list
/// position (`i`), outside `_refused`'s own body, and a `_refused` call
/// whose description is not a plain literal. Each as its source text.
List<String> leakyMessageParts(String source) {
  final found = _LeakyParts();
  parseString(content: source, throwIfDiagnostics: false).unit.accept(found);
  return found.found;
}

class _LeakyParts extends RecursiveAstVisitor<void> {
  final found = <String>[];

  @override
  void visitInterpolationExpression(InterpolationExpression node) {
    final inRefused =
        node.thisOrAncestorOfType<FunctionDeclaration>()?.name.lexeme ==
        '_refused';
    final allowed = inRefused ? const {'field', 'what'} : const {'field', 'i'};
    final expression = node.expression;
    if (expression is! SimpleIdentifier || !allowed.contains(expression.name)) {
      found.add(node.toSource());
    }
    super.visitInterpolationExpression(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.methodName.name == '_refused') {
      final arguments = node.argumentList.arguments;
      // The field path is the `field` parameter itself, or a string whose
      // interpolations the visitor above already holds to field and i.
      final fieldIsPath = switch (arguments.firstOrNull) {
        SimpleIdentifier(name: 'field') ||
        SimpleStringLiteral() ||
        StringInterpolation() => true,
        _ => false,
      };
      // The description is a plain literal, adjacent pieces included.
      final whatIsLiteral = switch (arguments.lastOrNull) {
        SimpleStringLiteral() => true,
        AdjacentStrings(:final strings) => strings.every(
          (s) => s is SimpleStringLiteral,
        ),
        _ => false,
      };
      if (arguments.length != 2 || !fieldIsPath || !whatIsLiteral) {
        found.add(node.toSource());
      }
    }
    super.visitMethodInvocation(node);
  }
}

void main() {
  test('every way of building one is counted, a catch clause is not', () {
    expect(
      formatExceptionSites('''
import 'dart:core' as core;
// FormatException( in a comment
final s = 'FormatException(';
void a() => throw FormatException('x');
void b() => throw new FormatException('x');
void c() => throw const FormatException('x');
final d = FormatException.new;
void e() {
  try {} on FormatException {}
}
void f() => throw core.FormatException('x');
void g() => throw const core.FormatException('x');
final h = core.FormatException.new;
'''),
      ['a', 'b', 'c', '', 'f', 'g', ''],
    );
  });

  test('every way a value could reach a message is found', () {
    expect(
      leakyMessageParts(r'''
Never _refused(String field, String what) =>
    throw FormatException('$field: $what');
void ok(String field, int i) {
  _refused('$field.x[$i]', 'plain');
  _refused(field, 'two ' 'parts');
}
void bad(String field, String raw, String what) {
  _refused(field, 'not $raw');
  _refused(field, what);
  _refused('$raw', 'plain');
  _refused(field, 'a ' 'b $raw');
  final s = 'echo ${raw.length}';
  _refused(raw, 'not a method');
  _refused(raw.toString(), 'plain');
}
'''),
      unorderedEquals([
        r'$raw',
        "_refused(field, 'not \$raw')",
        '_refused(field, what)',
        r'$raw',
        r'$raw',
        "_refused(field, 'a ' 'b \$raw')",
        r'${raw.length}',
        "_refused(raw, 'not a method')",
        "_refused(raw.toString(), 'plain')",
      ]),
    );
  });

  test('wire.dart puts no value into a refusal message', () {
    expect(
      leakyMessageParts(File('lib/src/wire.dart').readAsStringSync()),
      isEmpty,
      reason:
          'a message holds only the field path, list positions and a '
          'literal description',
    );
  });

  test('wire.dart builds a FormatException only in _refused, once', () {
    expect(
      formatExceptionSites(File('lib/src/wire.dart').readAsStringSync()),
      ['_refused'],
      reason:
          'every refusal goes through _refused, which is never handed the '
          'refused value',
    );
  });

  test('a decoder outside the boundary is found', () {
    expect(
      decodersOutsideTheBoundary('''
T _readAt<T>(String field, T Function() read) => read();
int decodeInside(Object? json, [String field = 'x']) => _readAt(field, () => 1);
int decodeBlock(Object? json) { return 1; }
int decodeArrow(Object? json) => 1;
int _decodePrivate(Object? json) => 1;
'''),
      ['decodeBlock', 'decodeArrow'],
      reason: 'a private helper is not a public decoder',
    );
  });

  test('the guards on wire.dart read what they guard', () {
    // Each guard above passes on an empty answer, which an empty file, a
    // syntax error or decoders moved into a class would also give. So
    // check they saw the file: its public decoders by name, and the
    // refusals they check.
    final unit = parseString(
      content: File('lib/src/wire.dart').readAsStringSync(),
    ).unit;
    expect(
      {
        for (final d in unit.declarations.whereType<FunctionDeclaration>())
          if (d.name.lexeme.startsWith('decode')) d.name.lexeme,
      },
      {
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
      },
    );
    final refusals = _RefusedCalls();
    unit.accept(refusals);
    expect(refusals.count, greaterThanOrEqualTo(20));
  });

  test('every public decoder in wire.dart reads through _readAt', () {
    expect(
      decodersOutsideTheBoundary(File('lib/src/wire.dart').readAsStringSync()),
      isEmpty,
      reason:
          'a FormatException from below this package can repeat its input, '
          'and _readAt is what keeps it from leaving',
    );
  });
}
