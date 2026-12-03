import '../expression/eval_value.dart';
import '../expression/evaluator.dart';
import '../models/calculation_result.dart';
import '../models/calculator_definition.dart';
import '../rounding/rounding_policy.dart';
import '../units/unit_registry.dart';

/// Motor de ejecución determinista para cualquier [CalculatorDefinition].
///
/// Flujo por ejecución:
/// 1. Normaliza entradas, valores por defecto y `select` scores.
/// 2. Convierte unidades numéricas a `canonicalUnit` dejando traza.
/// 3. Valida rangos estrictos (formateando el rango en la unidad elegida por
///    el usuario) y recopila alertas suaves (`warning_min`/`warning_max`).
/// 4. Evalúa pasos intermedios (`steps`), salidas (`outputs`), políticas de
///    redondeo y reglas de interpretación clínica.
class CalculatorEngine {
  CalculatorEngine({
    this.evaluator = const ExpressionEvaluator(),
    UnitRegistry? unitRegistry,
  }) : _units = unitRegistry ?? UnitRegistry.instance;

  static final RegExp _templatePlaceholderPattern =
      RegExp(r'\{([a-zA-Z_][a-zA-Z0-9_]*)\}');

  static const RoundingPolicy _displayBoundRounding = RoundingPolicy(
    decimals: 2,
    mode: RoundingMode.halfUp,
    stripTrailingZeros: true,
  );

  final ExpressionEvaluator evaluator;
  final UnitRegistry _units;

  /// Ejecuta [definition] con [inputs] provistos por el usuario/UI.
  ///
  /// - [now]: fecha de referencia determinista (útil en tests y para `today()`
  ///   o campos con `default_today: true`).
  /// - [outputUnits]: mapa opcional `{outputKey: targetUnit}` para convertir
  ///   salidas numéricas a otra unidad permitida.
  CalculationResult evaluate(
    CalculatorDefinition definition,
    Map<String, CalculatorInputValue> inputs, {
    DateTime? now,
    Map<String, String> outputUnits = const {},
  }) {
    final effectiveClock = now != null ? () => now : DateTime.now;
    final env = <String, EvalValue>{};
    final formattedValues = <String, String>{};
    final optionScores = <String, double>{};
    final fieldErrors = <FieldValidationError>[];
    final warnings = <CalculationWarning>[];
    final conversions = <UnitConversionTrace>[];

    // 1–3. Validar, convertir y normalizar entradas.
    for (final spec in definition.inputs) {
      final provided = inputs[spec.key];
      if (provided == null) {
        final fallback = _resolveDefault(spec, effectiveClock);
        if (fallback != null) {
          env[spec.key] = fallback.value;
          formattedValues[spec.key] = _formatEvalValue(fallback.value);
          if (fallback.score != null) {
            optionScores[spec.key] = fallback.score!;
          }
          continue;
        }
        if (spec.required) {
          fieldErrors.add(
            FieldValidationError(
              inputKey: spec.key,
              code: 'required',
              message: '${spec.label} es obligatorio.',
            ),
          );
        } else {
          env[spec.key] = const NullValue();
        }
        continue;
      }

      switch (spec.type) {
        case CalculatorInputType.number:
          _processNumberInput(
            spec: spec,
            provided: provided,
            env: env,
            formattedValues: formattedValues,
            fieldErrors: fieldErrors,
            warnings: warnings,
            conversions: conversions,
          );
        case CalculatorInputType.select:
          _processSelectInput(
            spec: spec,
            provided: provided,
            env: env,
            formattedValues: formattedValues,
            optionScores: optionScores,
            fieldErrors: fieldErrors,
          );
        case CalculatorInputType.boolean:
          if (provided.raw is! bool) {
            fieldErrors.add(
              FieldValidationError(
                inputKey: spec.key,
                code: 'invalid_type',
                message: '${spec.label} debe ser un valor Sí/No.',
              ),
            );
          } else {
            final b = provided.raw as bool;
            env[spec.key] = BoolValue(b);
            formattedValues[spec.key] = b ? 'Sí' : 'No';
          }
        case CalculatorInputType.date:
          _processDateInput(
            spec: spec,
            provided: provided,
            env: env,
            formattedValues: formattedValues,
            fieldErrors: fieldErrors,
          );
      }
    }

    if (fieldErrors.isNotEmpty) {
      return CalculationResult.validationFailure(
        definition: definition,
        fieldErrors: fieldErrors,
        warnings: warnings,
        unitConversions: conversions,
      );
    }

    // 4. Evaluar pasos intermedios.
    final stepTraces = <StepTrace>[];
    try {
      for (final step in definition.steps) {
        final value = evaluator.evaluateString(
          step.expression,
          variables: env,
          optionScores: optionScores,
          clock: effectiveClock,
        );
        env[step.key] = value;

        final formatted = switch (value) {
          NumberValue(:final value) => RoundingPolicy(
              decimals: step.decimals ?? 4,
              mode: RoundingMode.halfUp,
              stripTrailingZeros: step.decimals == null,
            ).apply(value).formatted,
          _ => _formatEvalValue(value),
        };
        formattedValues[step.key] = formatted;
        stepTraces.add(
          StepTrace(
            key: step.key,
            label: step.label,
            value: value,
            formattedValue: formatted,
            unit: step.unit,
            visible: step.visible,
          ),
        );
      }

      // 5. Evaluar salidas, redondear e interpretar.
      final evaluatedOutputs = <EvaluatedOutput>[];
      for (final outSpec in definition.outputs) {
        final evaluated = _evaluateOutput(
          outSpec: outSpec,
          env: env,
          formattedValues: formattedValues,
          optionScores: optionScores,
          clock: effectiveClock,
          requestedUnit: outputUnits[outSpec.key],
        );
        env[outSpec.key] = evaluated.value;
        formattedValues[outSpec.key] = evaluated.formattedValue;
        evaluatedOutputs.add(evaluated);
      }

      return CalculationResult(
        calculatorId: definition.id,
        calculatorVersion: definition.version,
        isSuccess: true,
        outputs: List.unmodifiable(evaluatedOutputs),
        steps: List.unmodifiable(stepTraces),
        unitConversions: List.unmodifiable(conversions),
        warnings: List.unmodifiable(warnings),
      );
    } on ExpressionSyntaxError catch (e) {
      return CalculationResult.evaluationFailure(
        definition: definition,
        error: 'Error de sintaxis en fórmula: ${e.message}',
        warnings: warnings,
        unitConversions: conversions,
        steps: stepTraces,
      );
    } on ExpressionEvaluationError catch (e) {
      return CalculationResult.evaluationFailure(
        definition: definition,
        error: e.message,
        warnings: warnings,
        unitConversions: conversions,
        steps: stepTraces,
      );
    } on UnitConversionError catch (e) {
      return CalculationResult.evaluationFailure(
        definition: definition,
        error: e.message,
        warnings: warnings,
        unitConversions: conversions,
        steps: stepTraces,
      );
    }
  }

  _DefaultResolution? _resolveDefault(
    CalculatorInput spec,
    DateTime Function() clock,
  ) {
    switch (spec.type) {
      case CalculatorInputType.number:
        if (spec.defaultValue is num) {
          return _DefaultResolution(
            NumberValue((spec.defaultValue! as num).toDouble()),
          );
        }
        return null;
      case CalculatorInputType.select:
        if (spec.defaultValue != null) {
          final key = spec.defaultValue.toString();
          for (final opt in spec.options) {
            if (opt.value == key) {
              return _DefaultResolution(StringValue(opt.value), score: opt.score);
            }
          }
        }
        return null;
      case CalculatorInputType.boolean:
        if (spec.defaultValue is bool) {
          return _DefaultResolution(BoolValue(spec.defaultValue! as bool));
        }
        if (!spec.required) {
          return const _DefaultResolution(BoolValue(false));
        }
        return null;
      case CalculatorInputType.date:
        if (spec.defaultToday) {
          return _DefaultResolution(DateValue(clock()));
        }
        if (spec.defaultValue is String) {
          return _DefaultResolution(
            DateValue.parseIso(spec.defaultValue! as String),
          );
        }
        return null;
    }
  }

  void _processNumberInput({
    required CalculatorInput spec,
    required CalculatorInputValue provided,
    required Map<String, EvalValue> env,
    required Map<String, String> formattedValues,
    required List<FieldValidationError> fieldErrors,
    required List<CalculationWarning> warnings,
    required List<UnitConversionTrace> conversions,
  }) {
    if (provided.raw is! num) {
      fieldErrors.add(
        FieldValidationError(
          inputKey: spec.key,
          code: 'invalid_type',
          message: '${spec.label} debe ser un valor numérico.',
        ),
      );
      return;
    }
    final rawVal = (provided.raw as num).toDouble();
    if (!rawVal.isFinite) {
      fieldErrors.add(
        FieldValidationError(
          inputKey: spec.key,
          code: 'invalid_number',
          message: '${spec.label} debe ser un número válido.',
        ),
      );
      return;
    }

    final selectedUnit = provided.unit?.trim().isNotEmpty == true
        ? provided.unit!.trim()
        : spec.effectiveDefaultUnit;
    var canonicalVal = rawVal;
    String? displayUnit = selectedUnit;

    if (spec.unitDimension != null && spec.canonicalUnit != null) {
      final dim = spec.unitDimension!;
      final fromUnit = selectedUnit ?? spec.canonicalUnit!;
      final resolvedFrom = _units.resolve(dim, fromUnit);
      final resolvedCanon = _units.resolve(dim, spec.canonicalUnit!);
      if (resolvedFrom == null || resolvedCanon == null) {
        fieldErrors.add(
          FieldValidationError(
            inputKey: spec.key,
            code: 'invalid_unit',
            message: 'Unidad "$fromUnit" no válida para ${spec.label}.',
          ),
        );
        return;
      }
      if (spec.allowedUnits.isNotEmpty &&
          !spec.allowedUnits
              .any((u) => _units.resolve(dim, u)?.symbol == resolvedFrom.symbol)) {
        fieldErrors.add(
          FieldValidationError(
            inputKey: spec.key,
            code: 'disallowed_unit',
            message:
                'La unidad "$fromUnit" no está permitida para ${spec.label}.',
          ),
        );
        return;
      }
      displayUnit = resolvedFrom.symbol;
      if (resolvedFrom.symbol != resolvedCanon.symbol) {
        canonicalVal = _units.convert(
          rawVal,
          dimension: dim,
          from: resolvedFrom.symbol,
          to: resolvedCanon.symbol,
        );
        conversions.add(
          UnitConversionTrace(
            inputKey: spec.key,
            inputLabel: spec.label,
            originalValue: rawVal,
            originalUnit: resolvedFrom.symbol,
            canonicalValue: canonicalVal,
            canonicalUnit: resolvedCanon.symbol,
          ),
        );
      }
    } else if (spec.customUnits.isNotEmpty && spec.canonicalUnit != null) {
      final fromUnit = selectedUnit ?? spec.canonicalUnit!;
      final selectable = spec.selectableUnits;
      if (!selectable.contains(fromUnit)) {
        fieldErrors.add(
          FieldValidationError(
            inputKey: spec.key,
            code: 'invalid_unit',
            message: 'Unidad "$fromUnit" no válida para ${spec.label}.',
          ),
        );
        return;
      }
      displayUnit = fromUnit;
      if (fromUnit != spec.canonicalUnit) {
        canonicalVal = _units.convertCustom(
          rawVal,
          canonicalUnit: spec.canonicalUnit!,
          customUnits: spec.customUnits,
          from: fromUnit,
          to: spec.canonicalUnit!,
        );
        conversions.add(
          UnitConversionTrace(
            inputKey: spec.key,
            inputLabel: spec.label,
            originalValue: rawVal,
            originalUnit: fromUnit,
            canonicalValue: canonicalVal,
            canonicalUnit: spec.canonicalUnit!,
          ),
        );
      }
    }

    // Validación de rangos estrictos y alertas suaves.
    if (spec.range != null) {
      final range = spec.range!;
      final belowMin = range.min != null &&
          (range.minExclusive
              ? canonicalVal <= range.min!
              : canonicalVal < range.min!);
      final aboveMax = range.max != null &&
          (range.maxExclusive
              ? canonicalVal >= range.max!
              : canonicalVal > range.max!);

      if (belowMin || aboveMax) {
        fieldErrors.add(
          FieldValidationError(
            inputKey: spec.key,
            code: 'out_of_range',
            message: _formatRangeMessage(
              spec: spec,
              min: range.min,
              max: range.max,
              minExclusive: range.minExclusive,
              maxExclusive: range.maxExclusive,
              displayUnit: displayUnit,
              isWarning: false,
            ),
          ),
        );
        return;
      }

      final warnLow =
          range.warningMin != null && canonicalVal < range.warningMin!;
      final warnHigh =
          range.warningMax != null && canonicalVal > range.warningMax!;
      if (warnLow || warnHigh) {
        warnings.add(
          CalculationWarning(
            inputKey: spec.key,
            code: warnLow ? 'below_typical_range' : 'above_typical_range',
            message: _formatRangeMessage(
              spec: spec,
              min: range.warningMin,
              max: range.warningMax,
              minExclusive: false,
              maxExclusive: false,
              displayUnit: displayUnit,
              isWarning: true,
            ),
          ),
        );
      }
    }

    env[spec.key] = NumberValue(canonicalVal);
    formattedValues[spec.key] =
        _displayBoundRounding.apply(canonicalVal).formatted;
  }

  void _processSelectInput({
    required CalculatorInput spec,
    required CalculatorInputValue provided,
    required Map<String, EvalValue> env,
    required Map<String, String> formattedValues,
    required Map<String, double> optionScores,
    required List<FieldValidationError> fieldErrors,
  }) {
    final chosen = provided.raw.toString().trim();
    SelectOption? matched;
    for (final opt in spec.options) {
      if (opt.value == chosen) {
        matched = opt;
        break;
      }
    }
    if (matched == null) {
      fieldErrors.add(
        FieldValidationError(
          inputKey: spec.key,
          code: 'invalid_option',
          message: 'Opción "$chosen" no válida para ${spec.label}.',
        ),
      );
      return;
    }
    env[spec.key] = StringValue(matched.value);
    formattedValues[spec.key] = matched.label;
    if (matched.score != null) {
      optionScores[spec.key] = matched.score!;
    }
  }

  void _processDateInput({
    required CalculatorInput spec,
    required CalculatorInputValue provided,
    required Map<String, EvalValue> env,
    required Map<String, String> formattedValues,
    required List<FieldValidationError> fieldErrors,
  }) {
    DateValue dateVal;
    try {
      if (provided.raw is DateValue) {
        dateVal = provided.raw as DateValue;
      } else if (provided.raw is DateTime) {
        dateVal = DateValue(provided.raw as DateTime);
      } else if (provided.raw is String) {
        dateVal = DateValue.parseIso(provided.raw as String);
      } else {
        throw const ExpressionEvaluationError(
          code: 'invalid_date',
          message: 'Se esperaba una fecha válida.',
        );
      }
    } on ExpressionEvaluationError catch (e) {
      fieldErrors.add(
        FieldValidationError(
          inputKey: spec.key,
          code: 'invalid_date',
          message: '${spec.label}: ${e.message}',
        ),
      );
      return;
    }

    env[spec.key] = dateVal;
    formattedValues[spec.key] = dateVal.toDisplayDate();
  }

  EvaluatedOutput _evaluateOutput({
    required CalculatorOutput outSpec,
    required Map<String, EvalValue> env,
    required Map<String, String> formattedValues,
    required Map<String, double> optionScores,
    required DateTime Function() clock,
    String? requestedUnit,
  }) {
    EvalValue value;
    double? rawNumber;
    double? roundedNumber;
    String formatted;
    String? finalUnit = outSpec.unit;

    switch (outSpec.type) {
      case CalculatorOutputType.number:
        final evaluated = evaluator.evaluateString(
          outSpec.expression!,
          variables: env,
          optionScores: optionScores,
          clock: clock,
        );
        if (evaluated is! NumberValue) {
          throw ExpressionEvaluationError(
            code: 'output_type_mismatch',
            message: 'La salida "${outSpec.key}" debe producir un número.',
          );
        }
        var numVal = evaluated.value;
        if (requestedUnit != null &&
            requestedUnit.trim().isNotEmpty &&
            outSpec.unit != null) {
          final target = requestedUnit.trim();
          if (outSpec.unitDimension != null) {
            final dim = outSpec.unitDimension!;
            final resolvedTarget = _units.resolve(dim, target);
            if (resolvedTarget == null) {
              throw UnitConversionError(
                code: 'unknown_unit',
                message: 'Unidad de salida "$target" no válida.',
              );
            }
            if (outSpec.allowedUnits.isNotEmpty &&
                !outSpec.allowedUnits.any(
                  (u) => _units.resolve(dim, u)?.symbol == resolvedTarget.symbol,
                )) {
              throw UnitConversionError(
                code: 'disallowed_unit',
                message: 'Unidad de salida "$target" no permitida.',
              );
            }
            numVal = _units.convert(
              numVal,
              dimension: dim,
              from: outSpec.unit!,
              to: resolvedTarget.symbol,
            );
            finalUnit = resolvedTarget.symbol;
          } else if (outSpec.customUnits.isNotEmpty) {
            numVal = _units.convertCustom(
              numVal,
              canonicalUnit: outSpec.unit!,
              customUnits: outSpec.customUnits,
              from: outSpec.unit!,
              to: target,
            );
            finalUnit = target;
          }
        }
        final roundingRes = outSpec.rounding.apply(numVal);
        rawNumber = roundingRes.rawValue;
        roundedNumber = roundingRes.roundedValue;
        formatted = roundingRes.formatted;
        value = NumberValue(roundedNumber);

      case CalculatorOutputType.date:
        final evaluated = evaluator.evaluateString(
          outSpec.expression!,
          variables: env,
          optionScores: optionScores,
          clock: clock,
        );
        if (evaluated is! DateValue) {
          throw ExpressionEvaluationError(
            code: 'output_type_mismatch',
            message: 'La salida "${outSpec.key}" debe producir una fecha.',
          );
        }
        value = evaluated;
        formatted = evaluated.toDisplayDate();

      case CalculatorOutputType.boolean:
        final evaluated = evaluator.evaluateString(
          outSpec.expression!,
          variables: env,
          optionScores: optionScores,
          clock: clock,
        );
        if (evaluated is! BoolValue) {
          throw ExpressionEvaluationError(
            code: 'output_type_mismatch',
            message: 'La salida "${outSpec.key}" debe producir un booleano.',
          );
        }
        value = evaluated;
        formatted = evaluated.value ? 'Sí' : 'No';

      case CalculatorOutputType.text:
        if (outSpec.template != null && outSpec.template!.isNotEmpty) {
          final rendered = outSpec.template!.replaceAllMapped(
            _templatePlaceholderPattern,
            (match) {
              final key = match.group(1)!;
              if (formattedValues.containsKey(key)) {
                return formattedValues[key]!;
              }
              final v = env[key];
              return v != null ? _formatEvalValue(v) : '';
            },
          );
          value = StringValue(rendered);
          formatted = rendered;
        } else {
          final evaluated = evaluator.evaluateString(
            outSpec.expression!,
            variables: env,
            optionScores: optionScores,
            clock: clock,
          );
          value = evaluated;
          formatted = _formatEvalValue(evaluated);
        }
    }

    // Evaluar interpretaciones sobre el valor mostrado (coherencia visual).
    InterpretationRule? matchedInterpretation;
    if (outSpec.interpretations.isNotEmpty) {
      final interpEnv = <String, EvalValue>{...env, 'value': value};
      for (final rule in outSpec.interpretations) {
        final cond = evaluator.evaluateString(
          rule.condition,
          variables: interpEnv,
          optionScores: optionScores,
          clock: clock,
        );
        if (cond is BoolValue && cond.value) {
          matchedInterpretation = rule;
          break;
        }
      }
    }

    return EvaluatedOutput(
      key: outSpec.key,
      label: outSpec.label,
      type: outSpec.type,
      value: value,
      rawNumber: rawNumber,
      roundedNumber: roundedNumber,
      formattedValue: formatted,
      unit: finalUnit,
      primary: outSpec.primary,
      interpretation: matchedInterpretation,
    );
  }

  String _formatRangeMessage({
    required CalculatorInput spec,
    required double? min,
    required double? max,
    required bool minExclusive,
    required bool maxExclusive,
    required String? displayUnit,
    required bool isWarning,
  }) {
    double toDisplay(double canonical) {
      if (displayUnit == null || spec.canonicalUnit == null) return canonical;
      if (spec.unitDimension != null) {
        return _units.convert(
          canonical,
          dimension: spec.unitDimension!,
          from: spec.canonicalUnit!,
          to: displayUnit,
        );
      }
      if (spec.customUnits.isNotEmpty) {
        return _units.convertCustom(
          canonical,
          canonicalUnit: spec.canonicalUnit!,
          customUnits: spec.customUnits,
          from: spec.canonicalUnit!,
          to: displayUnit,
        );
      }
      return canonical;
    }

    final unitSuffix =
        displayUnit != null && displayUnit.isNotEmpty ? ' $displayUnit' : '';
    final prefix = isWarning
        ? '${spec.label} está fuera del rango clínico habitual'
        : '${spec.label} debe estar';

    if (min != null && max != null) {
      final lo = _displayBoundRounding.apply(toDisplay(min)).formatted;
      final hi = _displayBoundRounding.apply(toDisplay(max)).formatted;
      return isWarning
          ? '$prefix ($lo – $hi$unitSuffix).'
          : '$prefix entre $lo y $hi$unitSuffix.';
    }
    if (min != null) {
      final lo = _displayBoundRounding.apply(toDisplay(min)).formatted;
      final cmp = minExclusive ? 'mayor que' : 'mayor o igual a';
      return isWarning
          ? '$prefix (mínimo habitual $lo$unitSuffix).'
          : '${spec.label} debe ser $cmp $lo$unitSuffix.';
    }
    final hi = _displayBoundRounding.apply(toDisplay(max!)).formatted;
    final cmp = maxExclusive ? 'menor que' : 'menor o igual a';
    return isWarning
        ? '$prefix (máximo habitual $hi$unitSuffix).'
        : '${spec.label} debe ser $cmp $hi$unitSuffix.';
  }

  static String _formatEvalValue(EvalValue value) {
    return switch (value) {
      NumberValue(:final value) =>
        _displayBoundRounding.apply(value).formatted,
      BoolValue(:final value) => value ? 'Sí' : 'No',
      StringValue(:final value) => value,
      DateValue() => value.toDisplayDate(),
      NullValue() => '',
    };
  }
}

class _DefaultResolution {
  const _DefaultResolution(this.value, {this.score});

  final EvalValue value;
  final double? score;
}
