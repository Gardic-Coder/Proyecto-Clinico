/// Tipos de valor evaluados por el motor de expresiones de calculadoras.
///
/// Todos los valores son inmutables y seguros frente a `NaN` / `Infinity`
/// para evitar resultados clínicos corruptos.
sealed class EvalValue {
  const EvalValue();
}

/// Valor numérico finito (IEEE-754 double).
final class NumberValue extends EvalValue {
  NumberValue(this.value) {
    if (!value.isFinite) {
      throw const ExpressionEvaluationError(
        code: 'non_finite_result',
        message: 'La operación produjo un resultado no finito (NaN o infinito).',
      );
    }
  }

  final double value;

  @override
  bool operator ==(Object other) =>
      other is NumberValue && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => 'NumberValue($value)';
}

/// Valor booleano.
final class BoolValue extends EvalValue {
  const BoolValue(this.value);

  final bool value;

  @override
  bool operator ==(Object other) => other is BoolValue && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => 'BoolValue($value)';
}

/// Valor de texto (usado para comparar opciones `select`, ej. `sexo == 'female'`).
final class StringValue extends EvalValue {
  const StringValue(this.value);

  final String value;

  @override
  bool operator ==(Object other) =>
      other is StringValue && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => 'StringValue($value)';
}

/// Fecha calendario normalizada a medianoche UTC (`YYYY-MM-DD`) para evitar
/// errores de cambio horario (DST) en cálculos como edad gestacional.
final class DateValue extends EvalValue {
  DateValue(DateTime date)
      : value = DateTime.utc(date.year, date.month, date.day);

  /// Parsea estrictamente una fecha ISO-8601 `YYYY-MM-DD`.
  factory DateValue.parseIso(String iso) {
    final trimmed = iso.trim();
    final match = _isoDatePattern.firstMatch(trimmed);
    if (match == null) {
      throw ExpressionEvaluationError(
        code: 'invalid_date',
        message: 'Fecha inválida "$iso": se esperaba formato YYYY-MM-DD.',
      );
    }
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final utc = DateTime.utc(year, month, day);
    if (utc.year != year || utc.month != month || utc.day != day) {
      throw ExpressionEvaluationError(
        code: 'invalid_date',
        message: 'La fecha "$iso" no existe en el calendario.',
      );
    }
    return DateValue(utc);
  }

  static final RegExp _isoDatePattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

  final DateTime value;

  /// Formato ISO-8601 `YYYY-MM-DD`.
  String toIsoDate() {
    final y = value.year.toString().padLeft(4, '0');
    final m = value.month.toString().padLeft(2, '0');
    final d = value.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  /// Formato legible `DD/MM/YYYY`.
  String toDisplayDate() {
    final d = value.day.toString().padLeft(2, '0');
    final m = value.month.toString().padLeft(2, '0');
    final y = value.year.toString().padLeft(4, '0');
    return '$d/$m/$y';
  }

  @override
  bool operator ==(Object other) => other is DateValue && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => 'DateValue(${toIsoDate()})';
}

/// Representa un valor opcional ausente (`null`).
final class NullValue extends EvalValue {
  const NullValue();

  @override
  bool operator ==(Object other) => other is NullValue;

  @override
  int get hashCode => 0;

  @override
  String toString() => 'NullValue()';
}

/// Error de sintaxis léxica o gramatical al parsear una expresión.
class ExpressionSyntaxError implements Exception {
  const ExpressionSyntaxError({
    required this.message,
    required this.offset,
  });

  final String message;
  final int offset;

  @override
  String toString() =>
      'ExpressionSyntaxError(offset: $offset, message: $message)';
}

/// Error en tiempo de evaluación (división por cero, dominio, tipos, límite).
class ExpressionEvaluationError implements Exception {
  const ExpressionEvaluationError({
    required this.code,
    required this.message,
  });

  final String code;
  final String message;

  @override
  String toString() =>
      'ExpressionEvaluationError(code: $code, message: $message)';
}
