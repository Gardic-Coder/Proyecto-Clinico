import '../expression/eval_value.dart';
import 'calculator_definition.dart';

/// Valor de entrada provisto por el usuario/UI al invocar [CalculatorEngine].
class CalculatorInputValue {
  const CalculatorInputValue._({
    required this.raw,
    this.unit,
  });

  factory CalculatorInputValue.number(double value, {String? unit}) =>
      CalculatorInputValue._(raw: value, unit: unit);

  factory CalculatorInputValue.select(String optionValue) =>
      CalculatorInputValue._(raw: optionValue);

  factory CalculatorInputValue.boolean(bool value) =>
      CalculatorInputValue._(raw: value);

  factory CalculatorInputValue.date(DateTime date) =>
      CalculatorInputValue._(raw: DateValue(date));

  factory CalculatorInputValue.dateIso(String isoDate) =>
      CalculatorInputValue._(raw: isoDate);

  final Object raw;
  final String? unit;
}

/// Traza de una conversión de unidad realizada antes de evaluar la fórmula.
class UnitConversionTrace {
  const UnitConversionTrace({
    required this.inputKey,
    required this.inputLabel,
    required this.originalValue,
    required this.originalUnit,
    required this.canonicalValue,
    required this.canonicalUnit,
  });

  final String inputKey;
  final String inputLabel;
  final double originalValue;
  final String originalUnit;
  final double canonicalValue;
  final String canonicalUnit;
}

/// Traza de un paso intermedio evaluado.
class StepTrace {
  const StepTrace({
    required this.key,
    required this.label,
    required this.value,
    required this.formattedValue,
    this.unit,
    this.visible = true,
  });

  final String key;
  final String label;
  final EvalValue value;
  final String formattedValue;
  final String? unit;
  final bool visible;
}

/// Error de validación asociado a un campo de entrada concreto.
class FieldValidationError {
  const FieldValidationError({
    required this.inputKey,
    required this.code,
    required this.message,
  });

  final String inputKey;
  final String code;
  final String message;

  @override
  String toString() => 'FieldValidationError($inputKey/$code: $message)';
}

/// Alerta clínica no bloqueante (por ejemplo fuera de `warning_min`/`warning_max`).
class CalculationWarning {
  const CalculationWarning({
    required this.inputKey,
    required this.code,
    required this.message,
  });

  final String inputKey;
  final String code;
  final String message;

  @override
  String toString() => 'CalculationWarning($inputKey/$code: $message)';
}

/// Resultado evaluado de una salida declarada en [CalculatorDefinition.outputs].
class EvaluatedOutput {
  const EvaluatedOutput({
    required this.key,
    required this.label,
    required this.type,
    required this.value,
    required this.formattedValue,
    this.rawNumber,
    this.roundedNumber,
    this.unit,
    this.primary = false,
    this.interpretation,
  });

  final String key;
  final String label;
  final CalculatorOutputType type;
  final EvalValue value;
  final String formattedValue;
  final double? rawNumber;
  final double? roundedNumber;
  final String? unit;
  final bool primary;
  final InterpretationRule? interpretation;
}

/// Resultado completo de ejecutar una calculadora en [CalculatorEngine].
class CalculationResult {
  const CalculationResult({
    required this.calculatorId,
    required this.calculatorVersion,
    required this.isSuccess,
    this.outputs = const [],
    this.steps = const [],
    this.unitConversions = const [],
    this.warnings = const [],
    this.fieldErrors = const [],
    this.evaluationError,
  });

  factory CalculationResult.validationFailure({
    required CalculatorDefinition definition,
    required List<FieldValidationError> fieldErrors,
    List<CalculationWarning> warnings = const [],
    List<UnitConversionTrace> unitConversions = const [],
  }) =>
      CalculationResult(
        calculatorId: definition.id,
        calculatorVersion: definition.version,
        isSuccess: false,
        fieldErrors: List.unmodifiable(fieldErrors),
        warnings: List.unmodifiable(warnings),
        unitConversions: List.unmodifiable(unitConversions),
      );

  factory CalculationResult.evaluationFailure({
    required CalculatorDefinition definition,
    required String error,
    List<CalculationWarning> warnings = const [],
    List<UnitConversionTrace> unitConversions = const [],
    List<StepTrace> steps = const [],
  }) =>
      CalculationResult(
        calculatorId: definition.id,
        calculatorVersion: definition.version,
        isSuccess: false,
        evaluationError: error,
        warnings: List.unmodifiable(warnings),
        unitConversions: List.unmodifiable(unitConversions),
        steps: List.unmodifiable(steps),
      );

  final String calculatorId;
  final int calculatorVersion;
  final bool isSuccess;
  final List<EvaluatedOutput> outputs;
  final List<StepTrace> steps;
  final List<UnitConversionTrace> unitConversions;
  final List<CalculationWarning> warnings;
  final List<FieldValidationError> fieldErrors;
  final String? evaluationError;

  /// Salida marcada como `primary` o, en su defecto, la primera salida.
  EvaluatedOutput? get primaryOutput {
    if (outputs.isEmpty) return null;
    for (final o in outputs) {
      if (o.primary) return o;
    }
    return outputs.first;
  }

  /// Busca una salida evaluada por clave.
  EvaluatedOutput? outputByKey(String key) {
    for (final o in outputs) {
      if (o.key == key) return o;
    }
    return null;
  }

  /// Pasos visibles listos para mostrar en el panel opcional de pasos (#21).
  List<StepTrace> get visibleSteps =>
      steps.where((s) => s.visible).toList(growable: false);
}
