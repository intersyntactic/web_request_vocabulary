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

void main() {
  test('every way of building one is counted, a catch clause is not', () {
    expect(
      formatExceptionSites('''
// FormatException( in a comment
final s = 'FormatException(';
void a() => throw FormatException('x');
void b() => throw new FormatException('x');
void c() => throw const FormatException('x');
final d = FormatException.new;
void e() {
  try {} on FormatException {}
}
'''),
      ['a', 'b', 'c', ''],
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
