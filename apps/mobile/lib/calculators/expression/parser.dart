import 'ast.dart';
import 'eval_value.dart';
import 'lexer.dart';

/// Parser descendente recursivo seguro para el lenguaje de fórmulas de MedNexo.
///
/// Precedencia (de menor a mayor):
/// 1. `||`
/// 2. `&&`
/// 3. `==`, `!=`
/// 4. `<`, `<=`, `>`, `>=`
/// 5. `+`, `-`
/// 6. `*`, `/`, `%`
/// 7. Unarios `-`, `+`, `!`
/// 8. `^` (asociativo a la derecha; `-2^2 == -(2^2)` y `2^-3 == 2^(-3)`)
/// 9. Literales, identificadores, llamadas a función y paréntesis `(...)`
class ExpressionParser {
  const ExpressionParser({
    this.maxLength = ExpressionLexer.defaultMaxExpressionLength,
    this.maxDepth = defaultMaxAstDepth,
  });

  /// Límite de profundidad del AST para impedir recursión abusiva.
  static const int defaultMaxAstDepth = 32;

  final int maxLength;
  final int maxDepth;

  ParsedExpression parse(String source) {
    final trimmed = source.trim();
    if (trimmed.isEmpty) {
      throw const ExpressionSyntaxError(
        message: 'La expresión no puede estar vacía.',
        offset: 0,
      );
    }

    final tokens = ExpressionLexer(maxLength: maxLength).tokenize(source);
    final state = _ParserState(tokens, maxDepth: maxDepth);
    final root = state.parseExpression();
    if (!state.isAtEnd) {
      final extra = state.current;
      throw ExpressionSyntaxError(
        message: 'Token inesperado "${extra.lexeme}" tras el fin de la expresión.',
        offset: extra.offset,
      );
    }
    return ParsedExpression(
      source: source,
      root: root,
      depth: state.maxObservedDepth,
    );
  }
}

class _ParserState {
  _ParserState(this.tokens, {required this.maxDepth});

  final List<Token> tokens;
  final int maxDepth;
  int _pos = 0;
  int _depth = 0;
  int maxObservedDepth = 0;

  Token get current => tokens[_pos];
  bool get isAtEnd => current.type == TokenType.eof;

  Token _advance() {
    final tok = tokens[_pos];
    if (!isAtEnd) _pos++;
    return tok;
  }

  bool _match(TokenType type) {
    if (current.type == type) {
      _advance();
      return true;
    }
    return false;
  }

  Token _expect(TokenType type, String message) {
    if (current.type == type) {
      return _advance();
    }
    throw ExpressionSyntaxError(
      message: message,
      offset: current.offset,
    );
  }

  T _withDepth<T>(T Function() body) {
    _depth++;
    if (_depth > maxObservedDepth) {
      maxObservedDepth = _depth;
    }
    if (_depth > maxDepth) {
      throw ExpressionSyntaxError(
        message:
            'La expresión excede la profundidad máxima permitida ($maxDepth niveles).',
        offset: current.offset,
      );
    }
    try {
      return body();
    } finally {
      _depth--;
    }
  }

  ExprNode parseExpression() => _parseOr();

  ExprNode _parseOr() {
    var left = _parseAnd();
    while (current.type == TokenType.orOr) {
      final op = _advance();
      final right = _withDepth(_parseAnd);
      left = BinaryNode(
        op: BinaryOp.or,
        left: left,
        right: right,
        offset: op.offset,
      );
    }
    return left;
  }

  ExprNode _parseAnd() {
    var left = _parseEquality();
    while (current.type == TokenType.andAnd) {
      final op = _advance();
      final right = _withDepth(_parseEquality);
      left = BinaryNode(
        op: BinaryOp.and,
        left: left,
        right: right,
        offset: op.offset,
      );
    }
    return left;
  }

  ExprNode _parseEquality() {
    var left = _parseComparison();
    while (current.type == TokenType.equalEqual ||
        current.type == TokenType.bangEqual) {
      final op = _advance();
      final binaryOp = op.type == TokenType.equalEqual
          ? BinaryOp.equal
          : BinaryOp.notEqual;
      final right = _withDepth(_parseComparison);
      left = BinaryNode(
        op: binaryOp,
        left: left,
        right: right,
        offset: op.offset,
      );
    }
    return left;
  }

  ExprNode _parseComparison() {
    var left = _parseAdditive();
    while (current.type == TokenType.less ||
        current.type == TokenType.lessEqual ||
        current.type == TokenType.greater ||
        current.type == TokenType.greaterEqual) {
      final op = _advance();
      final binaryOp = switch (op.type) {
        TokenType.less => BinaryOp.lessThan,
        TokenType.lessEqual => BinaryOp.lessOrEqual,
        TokenType.greater => BinaryOp.greaterThan,
        TokenType.greaterEqual => BinaryOp.greaterOrEqual,
        _ => throw StateError('Unreachable comparison token'),
      };
      final right = _withDepth(_parseAdditive);
      left = BinaryNode(
        op: binaryOp,
        left: left,
        right: right,
        offset: op.offset,
      );
    }
    return left;
  }

  ExprNode _parseAdditive() {
    var left = _parseMultiplicative();
    while (current.type == TokenType.plus || current.type == TokenType.minus) {
      final op = _advance();
      final binaryOp =
          op.type == TokenType.plus ? BinaryOp.add : BinaryOp.subtract;
      final right = _withDepth(_parseMultiplicative);
      left = BinaryNode(
        op: binaryOp,
        left: left,
        right: right,
        offset: op.offset,
      );
    }
    return left;
  }

  ExprNode _parseMultiplicative() {
    var left = _parseUnary();
    while (current.type == TokenType.star ||
        current.type == TokenType.slash ||
        current.type == TokenType.percent) {
      final op = _advance();
      final binaryOp = switch (op.type) {
        TokenType.star => BinaryOp.multiply,
        TokenType.slash => BinaryOp.divide,
        TokenType.percent => BinaryOp.modulo,
        _ => throw StateError('Unreachable multiplicative token'),
      };
      final right = _withDepth(_parseUnary);
      left = BinaryNode(
        op: binaryOp,
        left: left,
        right: right,
        offset: op.offset,
      );
    }
    return left;
  }

  ExprNode _parseUnary() {
    if (current.type == TokenType.minus ||
        current.type == TokenType.plus ||
        current.type == TokenType.bang) {
      final op = _advance();
      final unaryOp = switch (op.type) {
        TokenType.minus => UnaryOp.negate,
        TokenType.plus => UnaryOp.plus,
        TokenType.bang => UnaryOp.not,
        _ => throw StateError('Unreachable unary token'),
      };
      final operand = _withDepth(_parseUnary);
      return UnaryNode(op: unaryOp, operand: operand, offset: op.offset);
    }
    return _parsePower();
  }

  ExprNode _parsePower() {
    final left = _parsePrimary();
    if (current.type == TokenType.caret) {
      final op = _advance();
      // El exponente acepta operadores unarios (`2^-3`) y asocia a derecha (`2^3^2`).
      final right = _withDepth(_parseUnary);
      return BinaryNode(
        op: BinaryOp.power,
        left: left,
        right: right,
        offset: op.offset,
      );
    }
    return left;
  }

  ExprNode _parsePrimary() {
    final tok = current;
    switch (tok.type) {
      case TokenType.number:
        _advance();
        return LiteralNode(
          value: NumberValue(tok.numberValue!),
          offset: tok.offset,
        );
      case TokenType.string:
        _advance();
        return LiteralNode(
          value: StringValue(tok.stringValue!),
          offset: tok.offset,
        );
      case TokenType.trueLiteral:
        _advance();
        return LiteralNode(value: const BoolValue(true), offset: tok.offset);
      case TokenType.falseLiteral:
        _advance();
        return LiteralNode(value: const BoolValue(false), offset: tok.offset);
      case TokenType.nullLiteral:
        _advance();
        return LiteralNode(value: const NullValue(), offset: tok.offset);
      case TokenType.identifier:
        _advance();
        if (_match(TokenType.leftParen)) {
          final args = <ExprNode>[];
          if (current.type != TokenType.rightParen) {
            do {
              args.add(_withDepth(parseExpression));
            } while (_match(TokenType.comma));
          }
          _expect(
            TokenType.rightParen,
            'Se esperaba ")" para cerrar la llamada a "${tok.lexeme}".',
          );
          return CallNode(
            name: tok.lexeme,
            arguments: List.unmodifiable(args),
            offset: tok.offset,
          );
        }
        return VariableNode(name: tok.lexeme, offset: tok.offset);
      case TokenType.leftParen:
        _advance();
        final inner = _withDepth(parseExpression);
        _expect(
          TokenType.rightParen,
          'Se esperaba ")" para cerrar el paréntesis abierto en posición ${tok.offset}.',
        );
        return inner;
      default:
        throw ExpressionSyntaxError(
          message: tok.type == TokenType.eof
              ? 'Expresión incompleta: se esperaba un valor.'
              : 'Token inesperado "${tok.lexeme}": se esperaba un valor o identificador.',
          offset: tok.offset,
        );
    }
  }
}
