import 'field_type.dart';

/// Opción válida para campos `select` y `multiselect`.
class FieldOption {
  const FieldOption({
    required this.value,
    required this.label,
    this.synonyms = const [],
  });

  final String value;
  final String label;

  /// Sinónimos opcionales para extracción heurística y ML.
  final List<String> synonyms;

  factory FieldOption.fromJson(Map<String, dynamic> json) {
    final value = (json['value'] as String? ?? '').trim();
    final label = (json['label'] as String? ?? '').trim();
    final synRaw = json['synonyms'];
    final synonyms = synRaw is List
        ? synRaw
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList(growable: false)
        : const <String>[];
    return FieldOption(value: value, label: label, synonyms: synonyms);
  }

  Map<String, dynamic> toJson() => {
        'value': value,
        'label': label,
        if (synonyms.isNotEmpty) 'synonyms': synonyms,
      };

  FieldOption copyWith({
    String? value,
    String? label,
    List<String>? synonyms,
  }) =>
      FieldOption(
        value: value ?? this.value,
        label: label ?? this.label,
        synonyms: synonyms ?? this.synonyms,
      );

  @override
  bool operator ==(Object other) =>
      other is FieldOption &&
      other.value == value &&
      other.label == label &&
      _listEquals(other.synonyms, synonyms);

  @override
  int get hashCode => Object.hash(value, label, Object.hashAll(synonyms));
}

/// Reglas de validación por campo (números, longitudes, enteros y patrón).
class FieldValidation {
  const FieldValidation({
    this.min,
    this.max,
    this.maxLength,
    this.integer = false,
    this.pattern,
  });

  final double? min;
  final double? max;
  final int? maxLength;

  /// Si es `true` en campos `number`, exige enteros (proyecta a `integer` en ML).
  final bool integer;
  final String? pattern;

  bool get isEmpty =>
      min == null &&
      max == null &&
      maxLength == null &&
      !integer &&
      (pattern == null || pattern!.isEmpty);

  factory FieldValidation.fromJson(Map<String, dynamic> json) {
    double? readNum(String key) {
      final raw = json[key];
      if (raw == null) return null;
      if (raw is! num || !raw.isFinite) {
        throw FormatException('validation.$key debe ser un número finito.');
      }
      return raw.toDouble();
    }

    int? maxLength;
    final rawMaxLen = json['max_length'];
    if (rawMaxLen != null) {
      if (rawMaxLen is! int) {
        throw const FormatException('validation.max_length debe ser entero.');
      }
      maxLength = rawMaxLen;
    }

    return FieldValidation(
      min: readNum('min'),
      max: readNum('max'),
      maxLength: maxLength,
      integer: json['integer'] as bool? ?? false,
      pattern: (json['pattern'] as String?)?.trim(),
    );
  }

  Map<String, dynamic> toJson() => {
        if (min != null) 'min': min,
        if (max != null) 'max': max,
        if (maxLength != null) 'max_length': maxLength,
        if (integer) 'integer': true,
        if (pattern != null && pattern!.isNotEmpty) 'pattern': pattern,
      };

  FieldValidation copyWith({
    double? min,
    double? max,
    int? maxLength,
    bool? integer,
    String? pattern,
  }) =>
      FieldValidation(
        min: min ?? this.min,
        max: max ?? this.max,
        maxLength: maxLength ?? this.maxLength,
        integer: integer ?? this.integer,
        pattern: pattern ?? this.pattern,
      );

  @override
  bool operator ==(Object other) =>
      other is FieldValidation &&
      other.min == min &&
      other.max == max &&
      other.maxLength == maxLength &&
      other.integer == integer &&
      other.pattern == pattern;

  @override
  int get hashCode => Object.hash(min, max, maxLength, integer, pattern);
}

/// Definición declarativa de un campo dentro de una `TemplateVersion`.
///
/// La clave `key` es inmutable una vez publicada la versión: aunque se edite
/// `label`, las notas existentes y la IA siguen resolviendo el mismo campo.
class FieldDefinition {
  const FieldDefinition({
    required this.key,
    required this.label,
    required this.order,
    required this.type,
    this.description,
    this.placeholder,
    this.sectionKey,
    this.subtype,
    this.required = false,
    this.unit,
    this.pii = false,
    this.options = const [],
    this.validation,
    this.aiHints = const [],
    this.defaultValue,
  });

  final String key;
  final String label;

  /// Descripción semántica breve (clave para generalización zero-shot en ML #60).
  final String? description;
  final String? placeholder;
  final String? sectionKey;
  final int order;
  final FieldType type;
  final FieldSubtype? subtype;
  final bool required;
  final String? unit;

  /// Indica que el campo puede contener datos identificables (DeID / ML).
  final bool pii;
  final List<FieldOption> options;
  final FieldValidation? validation;

  /// Pistas semánticas opcionales para mapeo heurístico on-device (#29).
  final List<String> aiHints;
  final Object? defaultValue;

  FieldCardinality get cardinality => type.defaultCardinality;

  factory FieldDefinition.fromJson(Map<String, dynamic> json) {
    final key = (json['key'] as String? ?? '').trim();
    final label = (json['label'] as String? ?? '').trim();
    final orderRaw = json['order'];
    if (orderRaw is! int) {
      throw FormatException('fields[$key].order es obligatorio y debe ser entero.');
    }

    final rawType = json['type'] as String?;
    final type = FieldType.tryParse(rawType);
    if (type == null) {
      throw FormatException('fields[$key].type inválido: "$rawType".');
    }

    FieldSubtype? subtype;
    final rawSub = json['subtype'] as String?;
    if (rawSub != null && rawSub.trim().isNotEmpty) {
      subtype = FieldSubtype.tryParse(rawSub);
      if (subtype == null) {
        throw FormatException('fields[$key].subtype inválido: "$rawSub".');
      }
    }

    final optRaw = json['options'];
    final options = optRaw is List
        ? optRaw
            .map(
              (e) => FieldOption.fromJson(Map<String, dynamic>.from(e as Map)),
            )
            .toList(growable: false)
        : const <FieldOption>[];

    final valRaw = json['validation'];
    final validation = valRaw is Map
        ? FieldValidation.fromJson(Map<String, dynamic>.from(valRaw))
        : null;

    final hintsRaw = json['ai_hints'];
    final aiHints = hintsRaw is List
        ? hintsRaw
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList(growable: false)
        : const <String>[];

    return FieldDefinition(
      key: key,
      label: label,
      description: (json['description'] as String?)?.trim(),
      placeholder: (json['placeholder'] as String?)?.trim(),
      sectionKey: (json['section_key'] as String?)?.trim(),
      order: orderRaw,
      type: type,
      subtype: subtype,
      required: json['required'] as bool? ?? false,
      unit: (json['unit'] as String?)?.trim(),
      pii: json['pii'] as bool? ?? false,
      options: options,
      validation: validation,
      aiHints: aiHints,
      defaultValue: json['default_value'],
    );
  }

  Map<String, dynamic> toJson() => {
        'key': key,
        'label': label,
        if (description != null && description!.isNotEmpty)
          'description': description,
        if (placeholder != null && placeholder!.isNotEmpty)
          'placeholder': placeholder,
        if (sectionKey != null && sectionKey!.isNotEmpty)
          'section_key': sectionKey,
        'order': order,
        'type': type.wireName,
        if (subtype != null) 'subtype': subtype!.wireName,
        'required': required,
        if (unit != null && unit!.isNotEmpty) 'unit': unit,
        if (pii) 'pii': true,
        if (options.isNotEmpty)
          'options': options.map((o) => o.toJson()).toList(),
        if (validation != null && !validation!.isEmpty)
          'validation': validation!.toJson(),
        if (aiHints.isNotEmpty) 'ai_hints': aiHints,
        if (defaultValue != null) 'default_value': defaultValue,
      };

  FieldDefinition copyWith({
    String? key,
    String? label,
    String? description,
    String? placeholder,
    String? sectionKey,
    int? order,
    FieldType? type,
    FieldSubtype? subtype,
    bool? required,
    String? unit,
    bool? pii,
    List<FieldOption>? options,
    FieldValidation? validation,
    List<String>? aiHints,
    Object? defaultValue,
  }) =>
      FieldDefinition(
        key: key ?? this.key,
        label: label ?? this.label,
        description: description ?? this.description,
        placeholder: placeholder ?? this.placeholder,
        sectionKey: sectionKey ?? this.sectionKey,
        order: order ?? this.order,
        type: type ?? this.type,
        subtype: subtype ?? this.subtype,
        required: required ?? this.required,
        unit: unit ?? this.unit,
        pii: pii ?? this.pii,
        options: options ?? this.options,
        validation: validation ?? this.validation,
        aiHints: aiHints ?? this.aiHints,
        defaultValue: defaultValue ?? this.defaultValue,
      );

  @override
  bool operator ==(Object other) =>
      other is FieldDefinition &&
      other.key == key &&
      other.label == label &&
      other.description == description &&
      other.placeholder == placeholder &&
      other.sectionKey == sectionKey &&
      other.order == order &&
      other.type == type &&
      other.subtype == subtype &&
      other.required == required &&
      other.unit == unit &&
      other.pii == pii &&
      _listEquals(other.options, options) &&
      other.validation == validation &&
      _listEquals(other.aiHints, aiHints) &&
      other.defaultValue == defaultValue;

  @override
  int get hashCode => Object.hash(
        key,
        label,
        description,
        placeholder,
        sectionKey,
        order,
        type,
        subtype,
        required,
        unit,
        pii,
        Object.hashAll(options),
        validation,
        Object.hashAll(aiHints),
        defaultValue,
      );
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
