import 'eval_value.dart';

/// Operadores unarios soportados por el lenguaje de fórmulas.
enum UnaryOp {
  negate,
  plus,
  not,
}

/// Operadores binarios soportados por el lenguaje de fórmulas.
enum BinaryOp {
  add,
  subtract,
  multiply,
  divide,
  modulo,
  power,
  equal,
  notEqual,
  lessThan,
  lessOrEqual,
  greaterThan,
  greaterOrEqual,
  and,
  or,
}

/// Referencia estática a una llamada a función dentro del AST.
class FunctionCallSite {
  const FunctionCallSite({
    required this.name,
    required this.argCount,
    required this.offset,
  });

  final String name;
  final int argCount;
  final int offset;
}

/// Nodo inmutable del árbol sintáctico abstracto (AST).
sealed class ExprNode {
  const ExprNode({required this.offset});

  final int offset;
}

/// Literal primitivo (`NumberValue`, `BoolValue`, `StringValue`, `NullValue`).
final class LiteralNode extends ExprNode {
  const LiteralNode({
    required this.value,
    required super.offset,
  });

  final EvalValue value;
}

/// Referencia a una variable o constante (`peso`, `talla`, `PI`).
final class VariableNode extends ExprNode {
  const VariableNode({
    required this.name,
    required super.offset,
  });

  final String name;
}

/// Operación unaria (`-x`, `+x`, `!flag`).
final class UnaryNode extends ExprNode {
  const UnaryNode({
    required this.op,
    required this.operand,
    required super.offset,
  });

  final UnaryOp op;
  final ExprNode operand;
}

/// Operación binaria (`a + b`, `x >= 18.5`, `a && b`, `a ^ b`).
final class BinaryNode extends ExprNode {
  const BinaryNode({
    required this.op,
    required this.left,
    required this.right,
    required super.offset,
  });

  final BinaryOp op;
  final ExprNode left;
  final ExprNode right;
}

/// Llamada a función whitelisted (`pow(talla, 2)`, `if(cond, a, b)`).
final class CallNode extends ExprNode {
  const CallNode({
    required this.name,
    required this.arguments,
    required super.offset,
  });

  final String name;
  final List<ExprNode> arguments;
}

/// Resultado de parsear una expresión: AST + utilidades de análisis estático.
class ParsedExpression {
  const ParsedExpression({
    required this.source,
    required this.root,
    required this.depth,
  });

  final String source;
  final ExprNode root;
  final int depth;

  /// Devuelve el conjunto de identificadores referenciados en la expresión.
  Set<String> referencedVariables() {
    final result = <String>{};
    void visit(ExprNode node) {
      switch (node) {
        case LiteralNode():
          return;
        case VariableNode(:final name):
          result.add(name);
        case UnaryNode(:final operand):
          visit(operand);
        case BinaryNode(:final left, :final right):
          visit(left);
          visit(right);
        case CallNode(:final arguments):
          for (final arg in arguments) {
            visit(arg);
          }
      }
    }

    visit(root);
    return result;
  }

  /// Devuelve todas las invocaciones de funciones en orden de aparición.
  List<FunctionCallSite> referencedFunctions() {
    final result = <FunctionCallSite>[];
    void visit(ExprNode node) {
      switch (node) {
        case LiteralNode() || VariableNode():
          return;
        case UnaryNode(:final operand):
          visit(operand);
        case BinaryNode(:final left, :final right):
          visit(left);
          visit(right);
        case CallNode(:final name, :final arguments, :final offset):
          result.add(
            FunctionCallSite(
              name: name,
              argCount: arguments.length,
              offset: offset,
            ),
          );
          for (final arg in arguments) {
            visit(arg);
          }
      }
    }

    visit(root);
    return result;
  }
}
