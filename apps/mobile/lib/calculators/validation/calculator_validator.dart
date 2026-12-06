import '../expression/eval_value.dart';
import '../expression/evaluator.dart';
import '../expression/parser.dart';
import '../models/calculator_definition.dart';
import '../units/unit_registry.dart';

/// Problema concreto detectado al validar una [CalculatorDefinition].
class DefinitionIssue {
  const DefinitionIssue({
    required this.path,
    required this.code,
    required this.message,
  });

  final String path;
  final String code;
  final String message;

  @override
  String toString() => 'DefinitionIssue($path/$code: $message)';
}

/// Excepción lanzada cuando una [CalculatorDefinition] no supera la validación.
class CalculatorValidationException implements Exception {
  const CalculatorValidationException(this.issues);

  final List<DefinitionIssue> issues;

  @override
  String toString() =>
      'CalculatorValidationException(${issues.length} problema(s): ${issues.map((i) => i.toString()).join('; ')})';
}

/// Validador estático para definiciones JSON de calculadoras (oficiales y de usuario).
///
/// Verifica esquema, identificadores, unidades, rangos y compila todas las
/// expresiones antes de registrar o guardar una calculadora.
class CalculatorValidator {
  CalculatorValidator({
    this.parser = const ExpressionParser(),
    UnitRegistry? unitRegistry,
  }) : _units = unitRegistry ?? UnitRegistry.instance;

  static final RegExp _idPattern = RegExp(r'^[a-z0-9][a-z0-9_-]{1,63}$');
  static final RegExp _keyPattern = RegExp(r'^[a-zA-Z_][a-zA-Z0-9_]{0,63}$');
  static final RegExp _templatePlaceholderPattern =
      RegExp(r'\{([a-zA-Z_][a-zA-Z0-9_]*)\}');

  static const Set<String> _reservedKeys = {
    'true',
    'false',
    'null',
    'value',
    'PI',
    'E',
  };

  final ExpressionParser parser;
  final UnitRegistry _units;

  /// Valida [definition] y devuelve todos los problemas encontrados.
  List<DefinitionIssue> validate(CalculatorDefinition definition) {
    final issues = <DefinitionIssue>[];

    if (definition.contractVersion != kCalculatorContractVersion) {
      issues.add(
        DefinitionIssue(
          path: 'contract_version',
          code: 'unsupported_contract_version',
          message:
              'contract_version=${definition.contractVersion} no soportado; se esperaba $kCalculatorContractVersion.',
        ),
      );
    }

    if (!_idPattern.hasMatch(definition.id)) {
      issues.add(
        const DefinitionIssue(
          path: 'id',
          code: 'invalid_id',
          message:
              'El id debe usar minúsculas, números, guiones o guiones bajos (2..64 caracteres).',
        ),
      );
    }

    if (definition.version < 1) {
      issues.add(
        const DefinitionIssue(
          path: 'version',
          code: 'invalid_version',
          message: 'version debe ser mayor o igual a 1.',
        ),
      );
    }

    if (definition.title.trim().isEmpty) {
      issues.add(
        const DefinitionIssue(
          path: 'title',
          code: 'empty_title',
          message: 'El título de la calculadora es obligatorio.',
        ),
      );
    }

    if (definition.category.trim().isEmpty) {
      issues.add(
        const DefinitionIssue(
          path: 'category',
          code: 'empty_category',
          message: 'La categoría de la calculadora es obligatoria.',
        ),
      );
    }

    if (definition.inputs.isEmpty) {
      issues.add(
        const DefinitionIssue(
          path: 'inputs',
          code: 'empty_inputs',
          message: 'La calculadora debe definir al menos una entrada.',
        ),
      );
    }

    if (definition.outputs.isEmpty) {
      issues.add(
        const DefinitionIssue(
          path: 'outputs',
          code: 'empty_outputs',
          message: 'La calculadora debe definir al menos una salida.',
        ),
      );
    }

    final usedKeys = <String>{};
    final inputKeys = <String>{};

    for (var i = 0; i < definition.inputs.length; i++) {
      final input = definition.inputs[i];
      final path = 'inputs[$i]';
      _validateKey(input.key, path: '$path.key', usedKeys: usedKeys, issues: issues);
      if (input.label.trim().isEmpty) {
        issues.add(
          DefinitionIssue(
            path: '$path.label',
            code: 'empty_label',
            message: 'La etiqueta de la entrada "${input.key}" es obligatoria.',
          ),
        );
      }
      _validateInput(input, path: path, issues: issues);
      if (input.key.isNotEmpty) {
        inputKeys.add(input.key);
      }
    }

    final availableVars = <String>{
      ...ExpressionBuiltins.constants.keys,
      ...inputKeys,
    };

    for (var i = 0; i < definition.steps.length; i++) {
      final step = definition.steps[i];
      final path = 'steps[$i]';
      _validateKey(step.key, path: '$path.key', usedKeys: usedKeys, issues: issues);
      _validateExpression(
        step.expression,
        path: '$path.expression',
        allowedVariables: availableVars,
        issues: issues,
      );
      if (step.key.isNotEmpty) {
        availableVars.add(step.key);
      }
    }

    for (var i = 0; i < definition.outputs.length; i++) {
      final output = definition.outputs[i];
      final path = 'outputs[$i]';
      _validateKey(
        output.key,
        path: '$path.key',
        usedKeys: usedKeys,
        issues: issues,
      );
      if (output.label.trim().isEmpty) {
        issues.add(
          DefinitionIssue(
            path: '$path.label',
            code: 'empty_label',
            message: 'La etiqueta de la salida "${output.key}" es obligatoria.',
          ),
        );
      }

      if (output.type == CalculatorOutputType.text) {
        final hasTemplate =
            output.template != null && output.template!.trim().isNotEmpty;
        final hasExpr =
            output.expression != null && output.expression!.trim().isNotEmpty;
        if (!hasTemplate && !hasExpr) {
          issues.add(
            DefinitionIssue(
              path: path,
              code: 'missing_output_formula',
              message:
                  'La salida de texto "${output.key}" requiere "template" o "expression".',
            ),
          );
        } else if (hasTemplate) {
          _validateTemplate(
            output.template!,
            path: '$path.template',
            allowedVariables: availableVars,
            issues: issues,
          );
        } else {
          _validateExpression(
            output.expression!,
            path: '$path.expression',
            allowedVariables: availableVars,
            issues: issues,
          );
        }
      } else {
        if (output.expression == null || output.expression!.trim().isEmpty) {
          issues.add(
            DefinitionIssue(
              path: '$path.expression',
              code: 'missing_output_formula',
              message:
                  'La salida "${output.key}" requiere una expresión de cálculo.',
            ),
          );
        } else {
          _validateExpression(
            output.expression!,
            path: '$path.expression',
            allowedVariables: availableVars,
            issues: issues,
          );
        }
      }

      _validateOutputUnits(output, path: path, issues: issues);

      final interpVars = <String>{...availableVars, 'value'};
      for (var j = 0; j < output.interpretations.length; j++) {
        final rule = output.interpretations[j];
        final rPath = '$path.interpretations[$j]';
        if (rule.label.trim().isEmpty) {
          issues.add(
            DefinitionIssue(
              path: '$rPath.label',
              code: 'empty_label',
              message: 'Toda regla de interpretación requiere una etiqueta.',
            ),
          );
        }
        _validateExpression(
          rule.condition,
          path: '$rPath.condition',
          allowedVariables: interpVars,
          issues: issues,
        );
      }

      if (output.key.isNotEmpty) {
        availableVars.add(output.key);
      }
    }

    return issues;
  }

  /// Valida [definition] y lanza [CalculatorValidationException] si hay errores.
  void validateOrThrow(CalculatorDefinition definition) {
    final issues = validate(definition);
    if (issues.isNotEmpty) {
      throw CalculatorValidationException(issues);
    }
  }

  void _validateKey(
    String key, {
    required String path,
    required Set<String> usedKeys,
    required List<DefinitionIssue> issues,
  }) {
    if (!_keyPattern.hasMatch(key)) {
      issues.add(
        DefinitionIssue(
          path: path,
          code: 'invalid_key',
          message:
              'La clave "$key" debe ser un identificador válido (letras, números y "_").',
        ),
      );
      return;
    }
    if (_reservedKeys.contains(key)) {
      issues.add(
        DefinitionIssue(
          path: path,
          code: 'reserved_key',
          message: 'La clave "$key" está reservada por el motor.',
        ),
      );
      return;
    }
    if (!usedKeys.add(key)) {
      issues.add(
        DefinitionIssue(
          path: path,
          code: 'duplicate_key',
          message: 'La clave "$key" está duplicada en esta calculadora.',
        ),
      );
    }
  }

  void _validateInput(
    CalculatorInput input, {
    required String path,
    required List<DefinitionIssue> issues,
  }) {
    switch (input.type) {
      case CalculatorInputType.number:
        _validateNumberUnits(
          unitDimension: input.unitDimension,
          canonicalUnit: input.canonicalUnit,
          defaultUnit: input.defaultUnit,
          allowedUnits: input.allowedUnits,
          customUnits: input.customUnits,
          path: path,
          issues: issues,
        );
        if (input.range != null) {
          _validateRange(input.range!, path: '$path.range', issues: issues);
        }
        if (input.defaultValue != null && input.defaultValue is! num) {
          issues.add(
            DefinitionIssue(
              path: '$path.default_value',
              code: 'invalid_default_value',
              message: 'default_value en entrada numérica debe ser numérico.',
            ),
          );
        }
      case CalculatorInputType.select:
        if (input.options.length < 2) {
          issues.add(
            DefinitionIssue(
              path: '$path.options',
              code: 'insufficient_options',
              message:
                  'Las entradas tipo select requieren al menos 2 opciones.',
            ),
          );
        }
        final optionValues = <String>{};
        for (var i = 0; i < input.options.length; i++) {
          final opt = input.options[i];
          if (opt.value.isEmpty) {
            issues.add(
              DefinitionIssue(
                path: '$path.options[$i].value',
                code: 'empty_option_value',
                message: 'El valor de una opción select no puede estar vacío.',
              ),
            );
          } else if (!optionValues.add(opt.value)) {
            issues.add(
              DefinitionIssue(
                path: '$path.options[$i].value',
                code: 'duplicate_option_value',
                message: 'Opción duplicada "${opt.value}" en select.',
              ),
            );
          }
          if (opt.label.isEmpty) {
            issues.add(
              DefinitionIssue(
                path: '$path.options[$i].label',
                code: 'empty_option_label',
                message: 'La etiqueta de la opción "${opt.value}" es obligatoria.',
              ),
            );
          }
        }
        if (input.defaultValue != null &&
            !optionValues.contains(input.defaultValue.toString())) {
          issues.add(
            DefinitionIssue(
              path: '$path.default_value',
              code: 'invalid_default_value',
              message:
                  'default_value "${input.defaultValue}" no coincide con ninguna opción.',
            ),
          );
        }
      case CalculatorInputType.boolean:
        if (input.defaultValue != null && input.defaultValue is! bool) {
          issues.add(
            DefinitionIssue(
              path: '$path.default_value',
              code: 'invalid_default_value',
              message: 'default_value en entrada boolean debe ser true/false.',
            ),
          );
        }
      case CalculatorInputType.date:
        if (input.defaultValue != null) {
          if (input.defaultValue is! String) {
            issues.add(
              DefinitionIssue(
                path: '$path.default_value',
                code: 'invalid_default_value',
                message:
                    'default_value en entrada date debe ser una cadena YYYY-MM-DD.',
              ),
            );
          } else {
            try {
              DateValue.parseIso(input.defaultValue! as String);
            } on ExpressionEvaluationError catch (e) {
              issues.add(
                DefinitionIssue(
                  path: '$path.default_value',
                  code: 'invalid_default_value',
                  message: e.message,
                ),
              );
            }
          }
        }
    }
  }

  void _validateNumberUnits({
    required UnitDimension? unitDimension,
    required String? canonicalUnit,
    required String? defaultUnit,
    required List<String> allowedUnits,
    required List<CustomUnitSpec> customUnits,
    required String path,
    required List<DefinitionIssue> issues,
  }) {
    if (unitDimension != null && customUnits.isNotEmpty) {
      issues.add(
        DefinitionIssue(
          path: '$path.custom_units',
          code: 'conflicting_unit_modes',
          message:
              'Usa unit_dimension o custom_units, pero no ambos simultáneamente.',
        ),
      );
      return;
    }

    if (unitDimension != null) {
      if (canonicalUnit == null || canonicalUnit.isEmpty) {
        issues.add(
          DefinitionIssue(
            path: '$path.canonical_unit',
            code: 'missing_canonical_unit',
            message:
                'canonical_unit es obligatorio cuando se especifica unit_dimension.',
          ),
        );
      } else if (!_units.isSupported(unitDimension, canonicalUnit)) {
        issues.add(
          DefinitionIssue(
            path: '$path.canonical_unit',
            code: 'unknown_unit',
            message:
                'La unidad canónica "$canonicalUnit" no pertenece a "${unitDimension.wireName}".',
          ),
        );
      }

      for (final unit in allowedUnits) {
        if (!_units.isSupported(unitDimension, unit)) {
          issues.add(
            DefinitionIssue(
              path: '$path.allowed_units',
              code: 'unknown_unit',
              message:
                  'La unidad permitida "$unit" no pertenece a "${unitDimension.wireName}".',
            ),
          );
        }
      }

      if (defaultUnit != null && defaultUnit.isNotEmpty) {
        if (!_units.isSupported(unitDimension, defaultUnit)) {
          issues.add(
            DefinitionIssue(
              path: '$path.default_unit',
              code: 'unknown_unit',
              message:
                  'default_unit "$defaultUnit" no pertenece a "${unitDimension.wireName}".',
            ),
          );
        } else if (allowedUnits.isNotEmpty &&
            !allowedUnits.any(
              (u) =>
                  _units.resolve(unitDimension, u)?.symbol ==
                  _units.resolve(unitDimension, defaultUnit)?.symbol,
            )) {
          issues.add(
            DefinitionIssue(
              path: '$path.default_unit',
              code: 'default_unit_not_allowed',
              message:
                  'default_unit "$defaultUnit" debe figurar dentro de allowed_units.',
            ),
          );
        }
      }
      return;
    }

    if (customUnits.isNotEmpty) {
      if (canonicalUnit == null || canonicalUnit.isEmpty) {
        issues.add(
          DefinitionIssue(
            path: '$path.canonical_unit',
            code: 'missing_canonical_unit',
            message:
                'canonical_unit es obligatorio cuando se declaran custom_units.',
          ),
        );
        return;
      }

      final validSymbols = <String>{canonicalUnit};
      for (var i = 0; i < customUnits.length; i++) {
        final sym = customUnits[i].symbol;
        if (!validSymbols.add(sym)) {
          issues.add(
            DefinitionIssue(
              path: '$path.custom_units[$i].symbol',
              code: 'duplicate_custom_unit',
              message:
                  'El símbolo personalizado "$sym" está duplicado o coincide con canonical_unit.',
            ),
          );
        }
      }

      for (final unit in allowedUnits) {
        if (!validSymbols.contains(unit)) {
          issues.add(
            DefinitionIssue(
              path: '$path.allowed_units',
              code: 'unknown_custom_unit',
              message:
                  'La unidad "$unit" no está declarada ni como canonical_unit ni en custom_units.',
            ),
          );
        }
      }
      if (defaultUnit != null &&
          defaultUnit.isNotEmpty &&
          !validSymbols.contains(defaultUnit)) {
        issues.add(
          DefinitionIssue(
            path: '$path.default_unit',
            code: 'unknown_custom_unit',
            message: 'default_unit "$defaultUnit" no está declarada.',
          ),
        );
      }
    }
  }

  void _validateOutputUnits(
    CalculatorOutput output, {
    required String path,
    required List<DefinitionIssue> issues,
  }) {
    if (output.unitDimension == null && output.customUnits.isEmpty) return;
    _validateNumberUnits(
      unitDimension: output.unitDimension,
      canonicalUnit: output.unit,
      defaultUnit: output.unit,
      allowedUnits: output.allowedUnits,
      customUnits: output.customUnits,
      path: path,
      issues: issues,
    );
  }

  void _validateRange(
    InputRange range, {
    required String path,
    required List<DefinitionIssue> issues,
  }) {
    if (range.min != null && range.max != null) {
      if (range.min! > range.max!) {
        issues.add(
          DefinitionIssue(
            path: path,
            code: 'invalid_range',
            message: 'range.min (${range.min}) no puede ser mayor que range.max (${range.max}).',
          ),
        );
      } else if (range.min == range.max &&
          (range.minExclusive || range.maxExclusive)) {
        issues.add(
          DefinitionIssue(
            path: path,
            code: 'empty_range',
            message:
                'range.min == range.max con límite exclusivo define un rango vacío.',
          ),
        );
      }
    }
    if (range.warningMin != null &&
        range.warningMax != null &&
        range.warningMin! > range.warningMax!) {
      issues.add(
        DefinitionIssue(
          path: path,
          code: 'invalid_warning_range',
          message:
              'range.warning_min (${range.warningMin}) no puede ser mayor que range.warning_max (${range.warningMax}).',
        ),
      );
    }
  }

  void _validateExpression(
    String source, {
    required String path,
    required Set<String> allowedVariables,
    required List<DefinitionIssue> issues,
  }) {
    final parsed = () {
      try {
        return parser.parse(source);
      } on ExpressionSyntaxError catch (e) {
        issues.add(
          DefinitionIssue(
            path: path,
            code: 'syntax_error',
            message: 'Error de sintaxis en posición ${e.offset}: ${e.message}',
          ),
        );
        return null;
      }
    }();
    if (parsed == null) return;

    for (final call in parsed.referencedFunctions()) {
      final sig = ExpressionBuiltins.functions[call.name];
      if (sig == null) {
        issues.add(
          DefinitionIssue(
            path: path,
            code: 'unknown_function',
            message:
                'Función no permitida "${call.name}" en posición ${call.offset}.',
          ),
        );
      } else if (!sig.acceptsArgCount(call.argCount)) {
        issues.add(
          DefinitionIssue(
            path: path,
            code: 'invalid_arity',
            message:
                'La función "${call.name}" en posición ${call.offset} no acepta ${call.argCount} argumento(s).',
          ),
        );
      }
    }

    for (final variable in parsed.referencedVariables()) {
      if (!allowedVariables.contains(variable)) {
        issues.add(
          DefinitionIssue(
            path: path,
            code: 'unknown_variable',
            message:
                'Variable "$variable" no declarada (o referenciada antes de definirse).',
          ),
        );
      }
    }
  }

  void _validateTemplate(
    String template, {
    required String path,
    required Set<String> allowedVariables,
    required List<DefinitionIssue> issues,
  }) {
    for (final match in _templatePlaceholderPattern.allMatches(template)) {
      final name = match.group(1)!;
      if (!allowedVariables.contains(name)) {
        issues.add(
          DefinitionIssue(
            path: path,
            code: 'unknown_template_variable',
            message:
                'El marcador "{$name}" en la plantilla no corresponde a ninguna entrada, paso ni salida previa.',
          ),
        );
      }
    }
  }
}
