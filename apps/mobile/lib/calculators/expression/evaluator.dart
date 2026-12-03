import 'dart:math' as math;

import '../rounding/rounding_policy.dart';
import 'ast.dart';
import 'eval_value.dart';
import 'parser.dart';

/// Firma estática de una función whitelisted en el motor de expresiones.
class FunctionSignature {
  const FunctionSignature({
    required this.name,
    required this.minArgs,
    this.maxArgs,
  });

  final String name;
  final int minArgs;

  /// `null` indica función variádica (`>= minArgs`).
  final int? maxArgs;

  bool acceptsArgCount(int count) =>
      count >= minArgs && (maxArgs == null || count <= maxArgs!);
}

/// Catálogo único de constantes y funciones permitidas (compartido entre
/// evaluador y validador estático).
abstract final class ExpressionBuiltins {
  static const Map<String, double> constants = {
    'PI': math.pi,
    'E': math.e,
  };

  static const Map<String, FunctionSignature> functions = {
    // Control y tipos
    'if': FunctionSignature(name: 'if', minArgs: 3, maxArgs: 3),
    'coalesce': FunctionSignature(name: 'coalesce', minArgs: 2),
    'is_set': FunctionSignature(name: 'is_set', minArgs: 1, maxArgs: 1),
    'num': FunctionSignature(name: 'num', minArgs: 1, maxArgs: 1),
    // Matemáticas
    'abs': FunctionSignature(name: 'abs', minArgs: 1, maxArgs: 1),
    'sqrt': FunctionSignature(name: 'sqrt', minArgs: 1, maxArgs: 1),
    'pow': FunctionSignature(name: 'pow', minArgs: 2, maxArgs: 2),
    'min': FunctionSignature(name: 'min', minArgs: 2),
    'max': FunctionSignature(name: 'max', minArgs: 2),
    'clamp': FunctionSignature(name: 'clamp', minArgs: 3, maxArgs: 3),
    'round': FunctionSignature(name: 'round', minArgs: 1, maxArgs: 2),
    'floor': FunctionSignature(name: 'floor', minArgs: 1, maxArgs: 1),
    'ceil': FunctionSignature(name: 'ceil', minArgs: 1, maxArgs: 1),
    'trunc': FunctionSignature(name: 'trunc', minArgs: 1, maxArgs: 1),
    'mod': FunctionSignature(name: 'mod', minArgs: 2, maxArgs: 2),
    'ln': FunctionSignature(name: 'ln', minArgs: 1, maxArgs: 1),
    'log10': FunctionSignature(name: 'log10', minArgs: 1, maxArgs: 1),
    'exp': FunctionSignature(name: 'exp', minArgs: 1, maxArgs: 1),
    'sign': FunctionSignature(name: 'sign', minArgs: 1, maxArgs: 1),
    // Fechas calendario (UTC sin deriva DST)
    'days_between':
        FunctionSignature(name: 'days_between', minArgs: 2, maxArgs: 2),
    'add_days': FunctionSignature(name: 'add_days', minArgs: 2, maxArgs: 2),
    'years_between':
        FunctionSignature(name: 'years_between', minArgs: 2, maxArgs: 2),
    'today': FunctionSignature(name: 'today', minArgs: 0, maxArgs: 0),
  };
}

/// Evaluador seguro, determinista y sin efectos secundarios para fórmulas.
class ExpressionEvaluator {
  const ExpressionEvaluator({
    this.maxOperations = defaultMaxOperations,
    this.parser = const ExpressionParser(),
  });

  static const int defaultMaxOperations = 1000;

  final int maxOperations;
  final ExpressionParser parser;

  /// Parsea y evalúa [source] directamente con el contexto indicado.
  EvalValue evaluateString(
    String source, {
    Map<String, EvalValue> variables = const {},
    Map<String, double> optionScores = const {},
    DateTime Function()? clock,
  }) {
    final parsed = parser.parse(source);
    return evaluate(
      parsed,
      variables: variables,
      optionScores: optionScores,
      clock: clock,
    );
  }

  /// Evalúa un [ParsedExpression] ya parseado.
  EvalValue evaluate(
    ParsedExpression expression, {
    Map<String, EvalValue> variables = const {},
    Map<String, double> optionScores = const {},
    DateTime Function()? clock,
  }) {
    final ctx = _EvalContext(
      variables: variables,
      optionScores: optionScores,
      clock: clock ?? DateTime.now,
      maxOperations: maxOperations,
    );
    return ctx.eval(expression.root);
  }
}

class _EvalContext {
  _EvalContext({
    required this.variables,
    required this.optionScores,
    required this.clock,
    required this.maxOperations,
  });

  final Map<String, EvalValue> variables;
  final Map<String, double> optionScores;
  final DateTime Function() clock;
  final int maxOperations;
  int _ops = 0;

  void _tick() {
    _ops++;
    if (_ops > maxOperations) {
      throw ExpressionEvaluationError(
        code: 'operation_limit_exceeded',
        message:
            'La evaluación superó el límite de $maxOperations operaciones.',
      );
    }
  }

  EvalValue eval(ExprNode node) {
    _tick();
    return switch (node) {
      LiteralNode(:final value) => value,
      VariableNode(:final name) => _resolveVariable(name),
      UnaryNode(:final op, :final operand) => _evalUnary(op, operand),
      BinaryNode(:final op, :final left, :final right) =>
        _evalBinary(op, left, right),
      CallNode(:final name, :final arguments) => _evalCall(name, arguments),
    };
  }

  EvalValue _resolveVariable(String name) {
    final bound = variables[name];
    if (bound != null) return bound;
    final constant = ExpressionBuiltins.constants[name];
    if (constant != null) return NumberValue(constant);
    throw ExpressionEvaluationError(
      code: 'unknown_variable',
      message: 'Variable no definida: "$name".',
    );
  }

  EvalValue _evalUnary(UnaryOp op, ExprNode operand) {
    final val = eval(operand);
    return switch (op) {
      UnaryOp.negate => NumberValue(-_expectNumber(val, 'operador "-"')),
      UnaryOp.plus => NumberValue(_expectNumber(val, 'operador "+"')),
      UnaryOp.not => BoolValue(!_expectBool(val, 'operador "!"')),
    };
  }

  EvalValue _evalBinary(BinaryOp op, ExprNode leftNode, ExprNode rightNode) {
    // Cortocircuito lógico.
    if (op == BinaryOp.and) {
      final leftBool = _expectBool(eval(leftNode), 'operador "&&"');
      if (!leftBool) return const BoolValue(false);
      return BoolValue(_expectBool(eval(rightNode), 'operador "&&"'));
    }
    if (op == BinaryOp.or) {
      final leftBool = _expectBool(eval(leftNode), 'operador "||"');
      if (leftBool) return const BoolValue(true);
      return BoolValue(_expectBool(eval(rightNode), 'operador "||"'));
    }

    final left = eval(leftNode);
    final right = eval(rightNode);

    switch (op) {
      case BinaryOp.equal:
        return BoolValue(_valuesEqual(left, right));
      case BinaryOp.notEqual:
        return BoolValue(!_valuesEqual(left, right));
      case BinaryOp.lessThan:
      case BinaryOp.lessOrEqual:
      case BinaryOp.greaterThan:
      case BinaryOp.greaterOrEqual:
        return BoolValue(_compareOrdered(op, left, right));
      case BinaryOp.add:
        return NumberValue(
          _expectNumber(left, 'suma') + _expectNumber(right, 'suma'),
        );
      case BinaryOp.subtract:
        return NumberValue(
          _expectNumber(left, 'resta') - _expectNumber(right, 'resta'),
        );
      case BinaryOp.multiply:
        return NumberValue(
          _expectNumber(left, 'multiplicación') *
              _expectNumber(right, 'multiplicación'),
        );
      case BinaryOp.divide:
        final a = _expectNumber(left, 'división');
        final b = _expectNumber(right, 'división');
        if (b == 0.0) {
          throw const ExpressionEvaluationError(
            code: 'division_by_zero',
            message: 'División por cero.',
          );
        }
        return NumberValue(a / b);
      case BinaryOp.modulo:
        final a = _expectNumber(left, 'módulo');
        final b = _expectNumber(right, 'módulo');
        if (b == 0.0) {
          throw const ExpressionEvaluationError(
            code: 'division_by_zero',
            message: 'Módulo con divisor cero.',
          );
        }
        return NumberValue(a % b);
      case BinaryOp.power:
        final base = _expectNumber(left, 'potencia');
        final exp = _expectNumber(right, 'potencia');
        return _evalPower(base, exp);
      case BinaryOp.and:
      case BinaryOp.or:
        throw StateError('Handled by short-circuit');
    }
  }

  EvalValue _evalCall(String name, List<ExprNode> args) {
    final sig = ExpressionBuiltins.functions[name];
    if (sig == null) {
      throw ExpressionEvaluationError(
        code: 'unknown_function',
        message: 'Función no permitida o desconocida: "$name".',
      );
    }
    if (!sig.acceptsArgCount(args.length)) {
      final expected = sig.maxArgs == null
          ? 'al menos ${sig.minArgs}'
          : (sig.minArgs == sig.maxArgs
              ? '${sig.minArgs}'
              : 'entre ${sig.minArgs} y ${sig.maxArgs}');
      throw ExpressionEvaluationError(
        code: 'invalid_arity',
        message:
            'La función "$name" requiere $expected argumento(s), recibió ${args.length}.',
      );
    }

    // Funciones con evaluación especial / perezosa.
    switch (name) {
      case 'if':
        final cond = _expectBool(eval(args[0]), 'if()');
        return cond ? eval(args[1]) : eval(args[2]);
      case 'coalesce':
        for (final arg in args) {
          final v = eval(arg);
          if (v is! NullValue) return v;
        }
        return const NullValue();
      case 'is_set':
        final arg = args[0];
        if (arg is VariableNode && !variables.containsKey(arg.name)) {
          return const BoolValue(false);
        }
        return BoolValue(eval(arg) is! NullValue);
      case 'num':
        return _evalNum(args[0]);
      case 'today':
        return DateValue(clock());
    }

    // Funciones estrictas: evaluar todos los argumentos primero.
    final evaluated = [for (final arg in args) eval(arg)];
    return switch (name) {
      'abs' => NumberValue(_expectNumber(evaluated[0], 'abs()').abs()),
      'sqrt' => _evalSqrt(_expectNumber(evaluated[0], 'sqrt()')),
      'pow' => _evalPower(
          _expectNumber(evaluated[0], 'pow()'),
          _expectNumber(evaluated[1], 'pow()'),
        ),
      'min' => NumberValue(
          evaluated
              .map((v) => _expectNumber(v, 'min()'))
              .reduce((a, b) => a < b ? a : b),
        ),
      'max' => NumberValue(
          evaluated
              .map((v) => _expectNumber(v, 'max()'))
              .reduce((a, b) => a > b ? a : b),
        ),
      'clamp' => _evalClamp(
          _expectNumber(evaluated[0], 'clamp()'),
          _expectNumber(evaluated[1], 'clamp()'),
          _expectNumber(evaluated[2], 'clamp()'),
        ),
      'round' => _evalRound(evaluated),
      'floor' => NumberValue(
          _expectNumber(evaluated[0], 'floor()').floorToDouble(),
        ),
      'ceil' => NumberValue(
          _expectNumber(evaluated[0], 'ceil()').ceilToDouble(),
        ),
      'trunc' => NumberValue(
          _expectNumber(evaluated[0], 'trunc()').truncateToDouble(),
        ),
      'mod' => _evalMod(
          _expectNumber(evaluated[0], 'mod()'),
          _expectNumber(evaluated[1], 'mod()'),
        ),
      'ln' => _evalLn(_expectNumber(evaluated[0], 'ln()')),
      'log10' => _evalLog10(_expectNumber(evaluated[0], 'log10()')),
      'exp' => NumberValue(math.exp(_expectNumber(evaluated[0], 'exp()'))),
      'sign' => NumberValue(_expectNumber(evaluated[0], 'sign()').sign),
      'days_between' => _evalDaysBetween(evaluated[0], evaluated[1]),
      'add_days' => _evalAddDays(evaluated[0], evaluated[1]),
      'years_between' => _evalYearsBetween(evaluated[0], evaluated[1]),
      _ => throw ExpressionEvaluationError(
          code: 'unknown_function',
          message: 'Función no implementada: "$name".',
        ),
    };
  }

  NumberValue _evalNum(ExprNode arg) {
    if (arg is VariableNode && optionScores.containsKey(arg.name)) {
      return NumberValue(optionScores[arg.name]!);
    }
    final value = eval(arg);
    return switch (value) {
      NumberValue() => value,
      BoolValue(:final value) => NumberValue(value ? 1.0 : 0.0),
      StringValue(:final value) => _parseStringNumber(value),
      NullValue() => throw const ExpressionEvaluationError(
          code: 'null_value',
          message: 'No se puede convertir un valor ausente (null) a número.',
        ),
      DateValue() => throw const ExpressionEvaluationError(
          code: 'type_error',
          message: 'No se puede convertir una fecha directamente con num().',
        ),
    };
  }

  NumberValue _parseStringNumber(String raw) {
    final parsed = double.tryParse(raw.trim());
    if (parsed == null || !parsed.isFinite) {
      throw ExpressionEvaluationError(
        code: 'type_error',
        message: 'No se puede convertir el texto "$raw" a número.',
      );
    }
    return NumberValue(parsed);
  }

  NumberValue _evalSqrt(double x) {
    if (x < 0) {
      throw const ExpressionEvaluationError(
        code: 'math_domain_error',
        message: 'sqrt() requiere un argumento mayor o igual a 0.',
      );
    }
    return NumberValue(math.sqrt(x));
  }

  NumberValue _evalPower(double base, double exp) {
    if (base < 0 && exp != exp.truncateToDouble()) {
      throw const ExpressionEvaluationError(
        code: 'math_domain_error',
        message: 'No se puede elevar una base negativa a un exponente decimal.',
      );
    }
    if (base == 0 && exp < 0) {
      throw const ExpressionEvaluationError(
        code: 'division_by_zero',
        message: 'No se puede elevar 0 a un exponente negativo.',
      );
    }
    final res = math.pow(base, exp).toDouble();
    return NumberValue(res);
  }

  NumberValue _evalClamp(double x, double lo, double hi) {
    if (lo > hi) {
      throw const ExpressionEvaluationError(
        code: 'math_domain_error',
        message: 'clamp() requiere que mínimo <= máximo.',
      );
    }
    return NumberValue(x.clamp(lo, hi).toDouble());
  }

  NumberValue _evalRound(List<EvalValue> args) {
    final x = _expectNumber(args[0], 'round()');
    var decimals = 0;
    if (args.length == 2) {
      final rawDec = _expectNumber(args[1], 'round()');
      if (rawDec != rawDec.truncateToDouble() ||
          rawDec < RoundingPolicy.minDecimals ||
          rawDec > RoundingPolicy.maxDecimals) {
        throw const ExpressionEvaluationError(
          code: 'math_domain_error',
          message: 'round() requiere un número entero de decimales entre 0 y 6.',
        );
      }
      decimals = rawDec.toInt();
    }
    return NumberValue(RoundingPolicy(decimals: decimals).round(x));
  }

  NumberValue _evalMod(double a, double b) {
    if (b == 0.0) {
      throw const ExpressionEvaluationError(
        code: 'division_by_zero',
        message: 'mod() con divisor cero.',
      );
    }
    return NumberValue(a % b);
  }

  NumberValue _evalLn(double x) {
    if (x <= 0) {
      throw const ExpressionEvaluationError(
        code: 'math_domain_error',
        message: 'ln() requiere un argumento estrictamente positivo.',
      );
    }
    return NumberValue(math.log(x));
  }

  NumberValue _evalLog10(double x) {
    if (x <= 0) {
      throw const ExpressionEvaluationError(
        code: 'math_domain_error',
        message: 'log10() requiere un argumento estrictamente positivo.',
      );
    }
    return NumberValue(math.log(x) / math.ln10);
  }

  NumberValue _evalDaysBetween(EvalValue startVal, EvalValue endVal) {
    final start = _expectDate(startVal, 'days_between()');
    final end = _expectDate(endVal, 'days_between()');
    return NumberValue(end.difference(start).inDays.toDouble());
  }

  DateValue _evalAddDays(EvalValue dateVal, EvalValue daysVal) {
    final date = _expectDate(dateVal, 'add_days()');
    final days = _expectNumber(daysVal, 'add_days()');
    if (days != days.truncateToDouble()) {
      throw const ExpressionEvaluationError(
        code: 'math_domain_error',
        message: 'add_days() requiere un número entero de días.',
      );
    }
    return DateValue(DateTime.utc(date.year, date.month, date.day + days.toInt()));
  }

  NumberValue _evalYearsBetween(EvalValue birthVal, EvalValue refVal) {
    final start = _expectDate(birthVal, 'years_between()');
    final end = _expectDate(refVal, 'years_between()');
    var years = end.year - start.year;
    if (end.month < start.month ||
        (end.month == start.month && end.day < start.day)) {
      years--;
    }
    return NumberValue(years.toDouble());
  }

  static bool _valuesEqual(EvalValue a, EvalValue b) {
    if (a is NullValue || b is NullValue) {
      return a is NullValue && b is NullValue;
    }
    if (a is NumberValue && b is NumberValue) {
      return a.value == b.value;
    }
    if (a is BoolValue && b is BoolValue) {
      return a.value == b.value;
    }
    if (a is StringValue && b is StringValue) {
      return a.value == b.value;
    }
    if (a is DateValue && b is DateValue) {
      return a.value == b.value;
    }
    return false;
  }

  static bool _compareOrdered(BinaryOp op, EvalValue left, EvalValue right) {
    if (left is NumberValue && right is NumberValue) {
      return switch (op) {
        BinaryOp.lessThan => left.value < right.value,
        BinaryOp.lessOrEqual => left.value <= right.value,
        BinaryOp.greaterThan => left.value > right.value,
        BinaryOp.greaterOrEqual => left.value >= right.value,
        _ => throw StateError('Unreachable order op'),
      };
    }
    if (left is DateValue && right is DateValue) {
      final cmp = left.value.compareTo(right.value);
      return switch (op) {
        BinaryOp.lessThan => cmp < 0,
        BinaryOp.lessOrEqual => cmp <= 0,
        BinaryOp.greaterThan => cmp > 0,
        BinaryOp.greaterOrEqual => cmp >= 0,
        _ => throw StateError('Unreachable order op'),
      };
    }
    throw ExpressionEvaluationError(
      code: 'type_error',
      message:
          'Comparación de orden no soportada entre ${left.runtimeType} y ${right.runtimeType}.',
    );
  }

  static double _expectNumber(EvalValue value, String context) {
    if (value is NumberValue) return value.value;
    if (value is NullValue) {
      throw ExpressionEvaluationError(
        code: 'null_value',
        message: 'Se encontró un valor ausente (null) donde $context esperaba un número.',
      );
    }
    throw ExpressionEvaluationError(
      code: 'type_error',
      message: 'Tipo inválido en $context: se esperaba un número.',
    );
  }

  static bool _expectBool(EvalValue value, String context) {
    if (value is BoolValue) return value.value;
    if (value is NullValue) {
      throw ExpressionEvaluationError(
        code: 'null_value',
        message: 'Se encontró un valor ausente (null) donde $context esperaba un booleano.',
      );
    }
    throw ExpressionEvaluationError(
      code: 'type_error',
      message: 'Tipo inválido en $context: se esperaba un booleano.',
    );
  }

  static DateTime _expectDate(EvalValue value, String context) {
    if (value is DateValue) return value.value;
    if (value is NullValue) {
      throw ExpressionEvaluationError(
        code: 'null_value',
        message: 'Se encontró un valor ausente (null) donde $context esperaba una fecha.',
      );
    }
    throw ExpressionEvaluationError(
      code: 'type_error',
      message: 'Tipo inválido en $context: se esperaba una fecha.',
    );
  }
}
