import 'eval_value.dart';

/// Tipos de token producidos por [ExpressionLexer].
enum TokenType {
  number,
  string,
  identifier,
  trueLiteral,
  falseLiteral,
  nullLiteral,
  plus,
  minus,
  star,
  slash,
  percent,
  caret,
  equalEqual,
  bangEqual,
  less,
  lessEqual,
  greater,
  greaterEqual,
  andAnd,
  orOr,
  bang,
  leftParen,
  rightParen,
  comma,
  eof,
}

/// Token léxico con su posición de origen en caracteres.
class Token {
  const Token({
    required this.type,
    required this.lexeme,
    required this.offset,
    this.numberValue,
    this.stringValue,
  });

  final TokenType type;
  final String lexeme;
  final int offset;
  final double? numberValue;
  final String? stringValue;

  @override
  String toString() => 'Token($type, "$lexeme", @$offset)';
}

/// Tokenizador seguro y determinista para fórmulas clínicas y matemáticas.
class ExpressionLexer {
  const ExpressionLexer({
    this.maxLength = defaultMaxExpressionLength,
  });

  /// Límite de longitud para proteger contra fórmulas maliciosas o corruptas.
  static const int defaultMaxExpressionLength = 1024;

  final int maxLength;

  List<Token> tokenize(String source) {
    if (source.length > maxLength) {
      throw ExpressionSyntaxError(
        message: 'La expresión supera el límite de $maxLength caracteres.',
        offset: maxLength,
      );
    }

    final tokens = <Token>[];
    var i = 0;
    final n = source.length;

    while (i < n) {
      final ch = source.codeUnitAt(i);

      // Espacios en blanco.
      if (ch == 0x20 || ch == 0x09 || ch == 0x0A || ch == 0x0D) {
        i++;
        continue;
      }

      // Números (ej. 42, 3.14, .5, 1e-3, 2.5E+4).
      if (_isDigit(ch) ||
          (ch == 0x2E && i + 1 < n && _isDigit(source.codeUnitAt(i + 1)))) {
        final start = i;
        var hasDot = false;
        while (i < n && _isDigit(source.codeUnitAt(i))) {
          i++;
        }
        if (i < n && source.codeUnitAt(i) == 0x2E) {
          hasDot = true;
          i++;
          while (i < n && _isDigit(source.codeUnitAt(i))) {
            i++;
          }
        }
        if (i < n && source.codeUnitAt(i) == 0x2E) {
          throw ExpressionSyntaxError(
            message: 'Número mal formado: doble punto decimal.',
            offset: i,
          );
        }
        // Notación científica opcional.
        if (i < n &&
            (source.codeUnitAt(i) == 0x65 || source.codeUnitAt(i) == 0x45)) {
          final expPos = i;
          i++;
          if (i < n &&
              (source.codeUnitAt(i) == 0x2B || source.codeUnitAt(i) == 0x2D)) {
            i++;
          }
          if (i >= n || !_isDigit(source.codeUnitAt(i))) {
            throw ExpressionSyntaxError(
              message: 'Exponente científico incompleto en literal numérico.',
              offset: expPos,
            );
          }
          while (i < n && _isDigit(source.codeUnitAt(i))) {
            i++;
          }
        }
        // Evitar literales pegados a identificadores como `12abc`.
        if (i < n && _isIdentStart(source.codeUnitAt(i))) {
          throw ExpressionSyntaxError(
            message:
                'Literal numérico seguido inesperadamente por un identificador.',
            offset: i,
          );
        }
        final lexeme = source.substring(start, i);
        final parsed = double.tryParse(lexeme);
        if (parsed == null || !parsed.isFinite) {
          throw ExpressionSyntaxError(
            message: 'Número inválido o fuera de rango: "$lexeme".',
            offset: start,
          );
        }
        if (hasDot && lexeme == '.') {
          throw ExpressionSyntaxError(
            message: 'Punto decimal sin dígitos.',
            offset: start,
          );
        }
        tokens.add(
          Token(
            type: TokenType.number,
            lexeme: lexeme,
            offset: start,
            numberValue: parsed,
          ),
        );
        continue;
      }

      // Literales de texto con comilla simple o doble.
      if (ch == 0x27 || ch == 0x22) {
        final quote = ch;
        final start = i;
        i++;
        final buffer = StringBuffer();
        var closed = false;
        while (i < n) {
          final cur = source.codeUnitAt(i);
          if (cur == 0x5C) {
            if (i + 1 >= n) {
              throw ExpressionSyntaxError(
                message: 'Secuencia de escape incompleta al final del texto.',
                offset: i,
              );
            }
            final next = source.codeUnitAt(i + 1);
            if (next == 0x27 || next == 0x22 || next == 0x5C) {
              buffer.writeCharCode(next);
              i += 2;
              continue;
            }
            throw ExpressionSyntaxError(
              message: 'Secuencia de escape no soportada.',
              offset: i,
            );
          }
          if (cur == quote) {
            i++;
            closed = true;
            break;
          }
          buffer.writeCharCode(cur);
          i++;
        }
        if (!closed) {
          throw ExpressionSyntaxError(
            message: 'Literal de texto sin comilla de cierre.',
            offset: start,
          );
        }
        tokens.add(
          Token(
            type: TokenType.string,
            lexeme: source.substring(start, i),
            offset: start,
            stringValue: buffer.toString(),
          ),
        );
        continue;
      }

      // Identificadores y palabras clave.
      if (_isIdentStart(ch)) {
        final start = i;
        i++;
        while (i < n && _isIdentPart(source.codeUnitAt(i))) {
          i++;
        }
        final lexeme = source.substring(start, i);
        final type = switch (lexeme) {
          'true' => TokenType.trueLiteral,
          'false' => TokenType.falseLiteral,
          'null' => TokenType.nullLiteral,
          _ => TokenType.identifier,
        };
        tokens.add(Token(type: type, lexeme: lexeme, offset: start));
        continue;
      }

      // Operadores de 2 caracteres.
      if (i + 1 < n) {
        final two = source.substring(i, i + 2);
        final twoType = switch (two) {
          '==' => TokenType.equalEqual,
          '!=' => TokenType.bangEqual,
          '<=' => TokenType.lessEqual,
          '>=' => TokenType.greaterEqual,
          '&&' => TokenType.andAnd,
          '||' => TokenType.orOr,
          _ => null,
        };
        if (twoType != null) {
          tokens.add(Token(type: twoType, lexeme: two, offset: i));
          i += 2;
          continue;
        }
      }

      // Operadores y puntuación de 1 carácter.
      final one = source[i];
      final oneType = switch (one) {
        '+' => TokenType.plus,
        '-' => TokenType.minus,
        '*' => TokenType.star,
        '/' => TokenType.slash,
        '%' => TokenType.percent,
        '^' => TokenType.caret,
        '<' => TokenType.less,
        '>' => TokenType.greater,
        '!' => TokenType.bang,
        '(' => TokenType.leftParen,
        ')' => TokenType.rightParen,
        ',' => TokenType.comma,
        _ => null,
      };
      if (oneType != null) {
        tokens.add(Token(type: oneType, lexeme: one, offset: i));
        i++;
        continue;
      }

      throw ExpressionSyntaxError(
        message: 'Carácter no reconocido: "$one".',
        offset: i,
      );
    }

    tokens.add(Token(type: TokenType.eof, lexeme: '', offset: n));
    return tokens;
  }

  static bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

  static bool _isIdentStart(int c) =>
      (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F;

  static bool _isIdentPart(int c) => _isIdentStart(c) || _isDigit(c);
}
