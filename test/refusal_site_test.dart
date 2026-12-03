import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:test/test.dart';

/// Every place [source] builds or tears off a `FormatException`, as the
/// name of the function declaration it sits in ('' at top level).
///
/// Read from the parse tree, so a comment or a string can't count, and a
/// call, `new`, `const` and a `FormatException.new` tear-off all do. A
/// `catch` clause's `on FormatException` builds nothing and isn't counted.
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
  void visitSimpleIdentifier(SimpleIdentifier node) {
    // A call `FormatException(...)` and the left of a tear-off
    // `FormatException.new` parse, unresolved, as this identifier.
    if (node.name == 'FormatException') _record(node);
    super.visitSimpleIdentifier(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    // `new` and `const` name the class as a type, not an identifier.
    if (node.constructorName.type.name.lexeme == 'FormatException') {
      _record(node);
    }
    super.visitInstanceCreationExpression(node);
  }
}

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
'''),
      ['a', 'b', 'c', '', 'f', 'g'],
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
}
