import 'dart:convert';

import '../rounding/rounding_policy.dart';
import '../units/unit_registry.dart';

/// Versión actual del contrato JSON de definiciones de calculadoras.
const int kCalculatorContractVersion = 1;

/// Origen de una calculadora dentro de MedNexo.
enum CalculatorOrigin {
  official('official'),
  user('user');

  const CalculatorOrigin(this.wireName);

  final String wireName;

  static CalculatorOrigin? tryParse(String? raw) {
    if (raw == null) return null;
    for (final v in values) {
      if (v.wireName == raw) return v;
    }
    return null;
  }
}

/// Tipo de campo de entrada soportado por el motor declarativo.
enum CalculatorInputType {
  number('number'),
  select('select'),
  boolean('boolean'),
  date('date');

  const CalculatorInputType(this.wireName);

  final String wireName;

  static CalculatorInputType? tryParse(String? raw) {
    if (raw == null) return null;
    for (final v in values) {
      if (v.wireName == raw) return v;
    }
    return null;
  }
}

/// Tipo de resultado producido por una salida de calculadora.
enum CalculatorOutputType {
  number('number'),
  date('date'),
  text('text'),
  boolean('boolean');

  const CalculatorOutputType(this.wireName);

  final String wireName;

  static CalculatorOutputType? tryParse(String? raw) {
    if (raw == null) return null;
    for (final v in values) {
      if (v.wireName == raw) return v;
    }
    return null;
  }
}

/// Severidad visual/clínica de una regla de interpretación de salida.
enum InterpretationSeverity {
  info('info'),
  normal('normal'),
  warning('warning'),
  critical('critical');

  const InterpretationSeverity(this.wireName);

  final String wireName;

  static InterpretationSeverity? tryParse(String? raw) {
    if (raw == null) return null;
    for (final v in values) {
      if (v.wireName == raw) return v;
    }
    return null;
  }
}

/// Referencia bibliográfica o guía clínica asociada a una calculadora.
class CalculatorReference {
  const CalculatorReference({
    required this.label,
    this.citation,
    this.url,
  });

  final String label;
  final String? citation;
  final String? url;

  factory CalculatorReference.fromJson(Map<String, dynamic> json) {
    final label = (json['label'] as String? ?? '').trim();
    if (label.isEmpty) {
      throw const FormatException('references[].label es obligatorio.');
    }
    return CalculatorReference(
      label: label,
      citation: (json['citation'] as String?)?.trim(),
      url: (json['url'] as String?)?.trim(),
    );
  }

  Map<String, dynamic> toJson() => {
        'label': label,
        if (citation != null && citation!.isNotEmpty) 'citation': citation,
        if (url != null && url!.isNotEmpty) 'url': url,
      };
}

/// Opción seleccionable para una entrada de tipo [CalculatorInputType.select].
class SelectOption {
  const SelectOption({
    required this.value,
    required this.label,
    this.score,
  });

  final String value;
  final String label;

  /// Puntuación numérica opcional (usable vía `num(campo)` en scores clínicos).
  final double? score;

  factory SelectOption.fromJson(Map<String, dynamic> json) {
    final value = (json['value'] as String? ?? '').trim();
    final label = (json['label'] as String? ?? '').trim();
    final scoreRaw = json['score'];
    double? score;
    if (scoreRaw != null) {
      if (scoreRaw is! num || !scoreRaw.isFinite) {
        throw FormatException(
          'options[$value].score debe ser un número finito.',
        );
      }
      score = scoreRaw.toDouble();
    }
    return SelectOption(value: value, label: label, score: score);
  }

  Map<String, dynamic> toJson() => {
        'value': value,
        'label': label,
        if (score != null) 'score': score,
      };
}

/// Límites de validación estrictos y alertas suaves (en unidad canónica).
class InputRange {
  const InputRange({
    this.min,
    this.max,
    this.minExclusive = false,
    this.maxExclusive = false,
    this.warningMin,
    this.warningMax,
  });

  final double? min;
  final double? max;
  final bool minExclusive;
  final bool maxExclusive;
  final double? warningMin;
  final double? warningMax;

  factory InputRange.fromJson(Map<String, dynamic> json) {
    double? readOptNum(String key) {
      final raw = json[key];
      if (raw == null) return null;
      if (raw is! num || !raw.isFinite) {
        throw FormatException('range.$key debe ser un número finito.');
      }
      return raw.toDouble();
    }

    return InputRange(
      min: readOptNum('min'),
      max: readOptNum('max'),
      minExclusive: json['min_exclusive'] as bool? ?? false,
      maxExclusive: json['max_exclusive'] as bool? ?? false,
      warningMin: readOptNum('warning_min'),
      warningMax: readOptNum('warning_max'),
    );
  }

  Map<String, dynamic> toJson() => {
        if (min != null) 'min': min,
        if (max != null) 'max': max,
        if (minExclusive) 'min_exclusive': true,
        if (maxExclusive) 'max_exclusive': true,
        if (warningMin != null) 'warning_min': warningMin,
        if (warningMax != null) 'warning_max': warningMax,
      };
}

/// Definición declarativa de un campo de entrada de calculadora.
class CalculatorInput {
  const CalculatorInput({
    required this.key,
    required this.label,
    required this.type,
    this.required = true,
    this.hint,
    this.description,
    this.unitDimension,
    this.canonicalUnit,
    this.defaultUnit,
    this.allowedUnits = const [],
    this.customUnits = const [],
    this.range,
    this.options = const [],
    this.defaultValue,
    this.defaultToday = false,
  });

  final String key;
  final String label;
  final CalculatorInputType type;
  final bool required;
  final String? hint;
  final String? description;
  final UnitDimension? unitDimension;
  final String? canonicalUnit;
  final String? defaultUnit;
  final List<String> allowedUnits;
  final List<CustomUnitSpec> customUnits;
  final InputRange? range;
  final List<SelectOption> options;
  final Object? defaultValue;
  final bool defaultToday;

  /// Unidad por defecto efectiva para mostrar en UI / usar si se omite unidad.
  String? get effectiveDefaultUnit =>
      defaultUnit ??
      canonicalUnit ??
      (allowedUnits.isNotEmpty ? allowedUnits.first : null);

  /// Unidades seleccionables en el formulario para esta entrada.
  List<String> get selectableUnits {
    if (allowedUnits.isNotEmpty) return allowedUnits;
    if (customUnits.isNotEmpty && canonicalUnit != null) {
      return [canonicalUnit!, ...customUnits.map((u) => u.symbol)];
    }
    if (canonicalUnit != null) return [canonicalUnit!];
    return const [];
  }

  factory CalculatorInput.fromJson(Map<String, dynamic> json) {
    final key = (json['key'] as String? ?? '').trim();
    final label = (json['label'] as String? ?? '').trim();
    final rawType = json['type'] as String?;
    final type = CalculatorInputType.tryParse(rawType);
    if (type == null) {
      throw FormatException('inputs[$key].type inválido: "$rawType".');
    }

    UnitDimension? dimension;
    final rawDim = json['unit_dimension'] as String?;
    if (rawDim != null && rawDim.trim().isNotEmpty) {
      dimension = UnitDimension.tryParse(rawDim.trim());
      if (dimension == null) {
        throw FormatException(
          'inputs[$key].unit_dimension no reconocida: "$rawDim".',
        );
      }
    }

    final allowedRaw = json['allowed_units'];
    final allowedUnits = allowedRaw is List
        ? allowedRaw.map((e) => e.toString().trim()).toList(growable: false)
        : const <String>[];

    final customRaw = json['custom_units'];
    final customUnits = customRaw is List
        ? customRaw
            .map(
              (e) => CustomUnitSpec.fromJson(
                Map<String, dynamic>.from(e as Map),
              ),
            )
            .toList(growable: false)
        : const <CustomUnitSpec>[];

    final optionsRaw = json['options'];
    final options = optionsRaw is List
        ? optionsRaw
            .map(
              (e) => SelectOption.fromJson(Map<String, dynamic>.from(e as Map)),
            )
            .toList(growable: false)
        : const <SelectOption>[];

    final rangeRaw = json['range'];
    final range = rangeRaw is Map
        ? InputRange.fromJson(Map<String, dynamic>.from(rangeRaw))
        : null;

    return CalculatorInput(
      key: key,
      label: label,
      type: type,
      required: json['required'] as bool? ?? true,
      hint: (json['hint'] as String?)?.trim(),
      description: (json['description'] as String?)?.trim(),
      unitDimension: dimension,
      canonicalUnit: (json['canonical_unit'] as String?)?.trim(),
      defaultUnit: (json['default_unit'] as String?)?.trim(),
      allowedUnits: allowedUnits,
      customUnits: customUnits,
      range: range,
      options: options,
      defaultValue: json['default_value'],
      defaultToday: json['default_today'] as bool? ?? false,
    );
  }

  Map<String, dynamic> toJson() => {
        'key': key,
        'label': label,
        'type': type.wireName,
        'required': required,
        if (hint != null && hint!.isNotEmpty) 'hint': hint,
        if (description != null && description!.isNotEmpty)
          'description': description,
        if (unitDimension != null) 'unit_dimension': unitDimension!.wireName,
        if (canonicalUnit != null && canonicalUnit!.isNotEmpty)
          'canonical_unit': canonicalUnit,
        if (defaultUnit != null && defaultUnit!.isNotEmpty)
          'default_unit': defaultUnit,
        if (allowedUnits.isNotEmpty) 'allowed_units': allowedUnits,
        if (customUnits.isNotEmpty)
          'custom_units': customUnits.map((u) => u.toJson()).toList(),
        if (range != null) 'range': range!.toJson(),
        if (options.isNotEmpty)
          'options': options.map((o) => o.toJson()).toList(),
        if (defaultValue != null) 'default_value': defaultValue,
        if (defaultToday) 'default_today': true,
      };
}

/// Paso intermedio reutilizable y mostrable opcionalmente en la traza de cálculo.
class CalculatorStep {
  const CalculatorStep({
    required this.key,
    required this.label,
    required this.expression,
    this.unit,
    this.decimals,
    this.visible = true,
  });

  final String key;
  final String label;
  final String expression;
  final String? unit;
  final int? decimals;
  final bool visible;

  factory CalculatorStep.fromJson(Map<String, dynamic> json) {
    final key = (json['key'] as String? ?? '').trim();
    final label = (json['label'] as String? ?? key).trim();
    final expr = (json['expression'] as String? ?? '').trim();
    final rawDec = json['decimals'];
    int? decimals;
    if (rawDec != null) {
      if (rawDec is! int ||
          rawDec < RoundingPolicy.minDecimals ||
          rawDec > RoundingPolicy.maxDecimals) {
        throw FormatException(
          'steps[$key].decimals debe ser un entero entre 0 y 6.',
        );
      }
      decimals = rawDec;
    }
    return CalculatorStep(
      key: key,
      label: label,
      expression: expr,
      unit: (json['unit'] as String?)?.trim(),
      decimals: decimals,
      visible: json['visible'] as bool? ?? true,
    );
  }

  Map<String, dynamic> toJson() => {
        'key': key,
        'label': label,
        'expression': expression,
        if (unit != null && unit!.isNotEmpty) 'unit': unit,
        if (decimals != null) 'decimals': decimals,
        'visible': visible,
      };
}

/// Regla condicional de interpretación clínica sobre un resultado.
class InterpretationRule {
  const InterpretationRule({
    required this.condition,
    required this.label,
    this.severity = InterpretationSeverity.info,
    this.detail,
  });

  final String condition;
  final String label;
  final InterpretationSeverity severity;
  final String? detail;

  factory InterpretationRule.fromJson(Map<String, dynamic> json) {
    final condition = (json['condition'] as String? ?? '').trim();
    final label = (json['label'] as String? ?? '').trim();
    final rawSeverity = json['severity'] as String?;
    final severity = rawSeverity == null
        ? InterpretationSeverity.info
        : InterpretationSeverity.tryParse(rawSeverity);
    if (severity == null) {
      throw FormatException(
        'interpretations[].severity inválida: "$rawSeverity".',
      );
    }
    return InterpretationRule(
      condition: condition,
      label: label,
      severity: severity,
      detail: (json['detail'] as String?)?.trim(),
    );
  }

  Map<String, dynamic> toJson() => {
        'condition': condition,
        'label': label,
        'severity': severity.wireName,
        if (detail != null && detail!.isNotEmpty) 'detail': detail,
      };
}

/// Definición declarativa de una salida calculada.
class CalculatorOutput {
  const CalculatorOutput({
    required this.key,
    required this.label,
    this.type = CalculatorOutputType.number,
    this.expression,
    this.template,
    this.unit,
    this.unitDimension,
    this.allowedUnits = const [],
    this.customUnits = const [],
    this.rounding = const RoundingPolicy(),
    this.primary = false,
    this.interpretations = const [],
  });

  final String key;
  final String label;
  final CalculatorOutputType type;
  final String? expression;

  /// Plantilla segura de texto con marcadores `{variable}` (para tipo `text`).
  final String? template;
  final String? unit;
  final UnitDimension? unitDimension;
  final List<String> allowedUnits;
  final List<CustomUnitSpec> customUnits;
  final RoundingPolicy rounding;
  final bool primary;
  final List<InterpretationRule> interpretations;

  factory CalculatorOutput.fromJson(Map<String, dynamic> json) {
    final key = (json['key'] as String? ?? '').trim();
    final label = (json['label'] as String? ?? '').trim();
    final rawType = json['type'] as String?;
    final type = rawType == null
        ? CalculatorOutputType.number
        : CalculatorOutputType.tryParse(rawType);
    if (type == null) {
      throw FormatException('outputs[$key].type inválido: "$rawType".');
    }

    UnitDimension? dimension;
    final rawDim = json['unit_dimension'] as String?;
    if (rawDim != null && rawDim.trim().isNotEmpty) {
      dimension = UnitDimension.tryParse(rawDim.trim());
      if (dimension == null) {
        throw FormatException(
          'outputs[$key].unit_dimension no reconocida: "$rawDim".',
        );
      }
    }

    final allowedRaw = json['allowed_units'];
    final allowedUnits = allowedRaw is List
        ? allowedRaw.map((e) => e.toString().trim()).toList(growable: false)
        : const <String>[];

    final customRaw = json['custom_units'];
    final customUnits = customRaw is List
        ? customRaw
            .map(
              (e) => CustomUnitSpec.fromJson(
                Map<String, dynamic>.from(e as Map),
              ),
            )
            .toList(growable: false)
        : const <CustomUnitSpec>[];

    final roundingRaw = json['rounding'];
    final rounding = roundingRaw is Map
        ? RoundingPolicy.fromJson(Map<String, dynamic>.from(roundingRaw))
        : const RoundingPolicy();

    final interpRaw = json['interpretations'];
    final interpretations = interpRaw is List
        ? interpRaw
            .map(
              (e) => InterpretationRule.fromJson(
                Map<String, dynamic>.from(e as Map),
              ),
            )
            .toList(growable: false)
        : const <InterpretationRule>[];

    return CalculatorOutput(
      key: key,
      label: label,
      type: type,
      expression: (json['expression'] as String?)?.trim(),
      template: (json['template'] as String?)?.trim(),
      unit: (json['unit'] as String?)?.trim(),
      unitDimension: dimension,
      allowedUnits: allowedUnits,
      customUnits: customUnits,
      rounding: rounding,
      primary: json['primary'] as bool? ?? false,
      interpretations: interpretations,
    );
  }

  Map<String, dynamic> toJson() => {
        'key': key,
        'label': label,
        'type': type.wireName,
        if (expression != null && expression!.isNotEmpty)
          'expression': expression,
        if (template != null && template!.isNotEmpty) 'template': template,
        if (unit != null && unit!.isNotEmpty) 'unit': unit,
        if (unitDimension != null) 'unit_dimension': unitDimension!.wireName,
        if (allowedUnits.isNotEmpty) 'allowed_units': allowedUnits,
        if (customUnits.isNotEmpty)
          'custom_units': customUnits.map((u) => u.toJson()).toList(),
        if (type == CalculatorOutputType.number) 'rounding': rounding.toJson(),
        if (primary) 'primary': true,
        if (interpretations.isNotEmpty)
          'interpretations': interpretations.map((i) => i.toJson()).toList(),
      };
}

/// Definición declarativa completa de una calculadora (oficial o de usuario).
///
/// Contrato JSON `v1`: una misma estructura alimenta calculadoras oficiales
/// empaquetadas como assets y calculadoras personalizadas creadas por usuarios.
class CalculatorDefinition {
  const CalculatorDefinition({
    this.contractVersion = kCalculatorContractVersion,
    required this.id,
    this.version = 1,
    this.origin = CalculatorOrigin.official,
    required this.title,
    this.shortTitle,
    required this.category,
    this.tags = const [],
    this.description = '',
    this.clinicalNote,
    this.references = const [],
    required this.inputs,
    this.steps = const [],
    required this.outputs,
  });

  final int contractVersion;
  final String id;
  final int version;
  final CalculatorOrigin origin;
  final String title;
  final String? shortTitle;
  final String category;
  final List<String> tags;
  final String description;
  final String? clinicalNote;
  final List<CalculatorReference> references;
  final List<CalculatorInput> inputs;
  final List<CalculatorStep> steps;
  final List<CalculatorOutput> outputs;

  factory CalculatorDefinition.fromJsonString(String rawJson) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException(
        'La definición de calculadora debe ser un objeto JSON raíz.',
      );
    }
    return CalculatorDefinition.fromJson(decoded);
  }

  factory CalculatorDefinition.fromJson(Map<String, dynamic> json) {
    final contractVersionRaw = json['contract_version'];
    if (contractVersionRaw is! int) {
      throw const FormatException(
        'contract_version es obligatorio y debe ser entero.',
      );
    }

    final versionRaw = json['version'] ?? 1;
    if (versionRaw is! int) {
      throw const FormatException('version debe ser entero.');
    }

    final rawOrigin = json['origin'] as String?;
    final origin = rawOrigin == null
        ? CalculatorOrigin.user
        : CalculatorOrigin.tryParse(rawOrigin);
    if (origin == null) {
      throw FormatException('origin inválido: "$rawOrigin".');
    }

    final tagsRaw = json['tags'];
    final tags = tagsRaw is List
        ? tagsRaw
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList(growable: false)
        : const <String>[];

    final refsRaw = json['references'];
    final references = refsRaw is List
        ? refsRaw
            .map(
              (e) => CalculatorReference.fromJson(
                Map<String, dynamic>.from(e as Map),
              ),
            )
            .toList(growable: false)
        : const <CalculatorReference>[];

    final inputsRaw = json['inputs'];
    final inputs = inputsRaw is List
        ? inputsRaw
            .map(
              (e) => CalculatorInput.fromJson(
                Map<String, dynamic>.from(e as Map),
              ),
            )
            .toList(growable: false)
        : const <CalculatorInput>[];

    final stepsRaw = json['steps'];
    final steps = stepsRaw is List
        ? stepsRaw
            .map(
              (e) => CalculatorStep.fromJson(
                Map<String, dynamic>.from(e as Map),
              ),
            )
            .toList(growable: false)
        : const <CalculatorStep>[];

    final outputsRaw = json['outputs'];
    final outputs = outputsRaw is List
        ? outputsRaw
            .map(
              (e) => CalculatorOutput.fromJson(
                Map<String, dynamic>.from(e as Map),
              ),
            )
            .toList(growable: false)
        : const <CalculatorOutput>[];

    return CalculatorDefinition(
      contractVersion: contractVersionRaw,
      id: (json['id'] as String? ?? '').trim(),
      version: versionRaw,
      origin: origin,
      title: (json['title'] as String? ?? '').trim(),
      shortTitle: (json['short_title'] as String?)?.trim(),
      category: (json['category'] as String? ?? '').trim(),
      tags: tags,
      description: (json['description'] as String? ?? '').trim(),
      clinicalNote: (json['clinical_note'] as String?)?.trim(),
      references: references,
      inputs: inputs,
      steps: steps,
      outputs: outputs,
    );
  }

  Map<String, dynamic> toJson() => {
        'contract_version': contractVersion,
        'id': id,
        'version': version,
        'origin': origin.wireName,
        'title': title,
        if (shortTitle != null && shortTitle!.isNotEmpty)
          'short_title': shortTitle,
        'category': category,
        if (tags.isNotEmpty) 'tags': tags,
        if (description.isNotEmpty) 'description': description,
        if (clinicalNote != null && clinicalNote!.isNotEmpty)
          'clinical_note': clinicalNote,
        if (references.isNotEmpty)
          'references': references.map((r) => r.toJson()).toList(),
        'inputs': inputs.map((i) => i.toJson()).toList(),
        if (steps.isNotEmpty) 'steps': steps.map((s) => s.toJson()).toList(),
        'outputs': outputs.map((o) => o.toJson()).toList(),
      };

  String toJsonString({bool pretty = true}) {
    if (pretty) {
      return const JsonEncoder.withIndent('  ').convert(toJson());
    }
    return jsonEncode(toJson());
  }

  CalculatorDefinition copyWith({
    int? contractVersion,
    String? id,
    int? version,
    CalculatorOrigin? origin,
    String? title,
    String? shortTitle,
    String? category,
    List<String>? tags,
    String? description,
    String? clinicalNote,
    List<CalculatorReference>? references,
    List<CalculatorInput>? inputs,
    List<CalculatorStep>? steps,
    List<CalculatorOutput>? outputs,
  }) {
    return CalculatorDefinition(
      contractVersion: contractVersion ?? this.contractVersion,
      id: id ?? this.id,
      version: version ?? this.version,
      origin: origin ?? this.origin,
      title: title ?? this.title,
      shortTitle: shortTitle ?? this.shortTitle,
      category: category ?? this.category,
      tags: tags ?? this.tags,
      description: description ?? this.description,
      clinicalNote: clinicalNote ?? this.clinicalNote,
      references: references ?? this.references,
      inputs: inputs ?? this.inputs,
      steps: steps ?? this.steps,
      outputs: outputs ?? this.outputs,
    );
  }
}
