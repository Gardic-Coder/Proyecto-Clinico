import '../models/field_definition.dart';
import '../models/field_type.dart';
import '../models/note_models.dart';
import '../models/template_models.dart';

/// Problema estructurado de validación sobre una plantilla o nota.
class TemplateIssue {
  const TemplateIssue({
    required this.path,
    required this.code,
    required this.message,
  });

  final String path;
  final String code;
  final String message;

  @override
  String toString() => 'TemplateIssue($path/$code: $message)';
}

/// Excepción lanzada cuando una plantilla o versión no supera la validación.
class TemplateValidationException implements Exception {
  const TemplateValidationException(this.issues);

  final List<TemplateIssue> issues;

  @override
  String toString() =>
      'TemplateValidationException(${issues.length} problema(s): ${issues.map((i) => i.toString()).join('; ')})';
}

/// Validador estático del Contrato `v1` para [Template] y [TemplateVersion].
class TemplateValidator {
  const TemplateValidator();

  static final RegExp _keyPattern = RegExp(r'^[a-z][a-z0-9_]{0,63}$');
  static final RegExp _slugPattern = RegExp(r'^[a-z0-9][a-z0-9_-]{1,63}$');
  static final RegExp _isoDatePattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');
  static final RegExp _isoDateTimePattern = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})(?::(\d{2}))?(?:Z|[+-]\d{2}:\d{2})?$',
  );

  /// Valida una [Template] completa y todas sus versiones históricas.
  List<TemplateIssue> validateTemplate(Template template) {
    final issues = <TemplateIssue>[];

    if (template.id.isEmpty) {
      issues.add(
        const TemplateIssue(
          path: 'id',
          code: 'empty_id',
          message: 'El id de la plantilla es obligatorio.',
        ),
      );
    }

    if (template.origin == TemplateOrigin.seed &&
        (template.slug == null || template.slug!.isEmpty)) {
      issues.add(
        const TemplateIssue(
          path: 'slug',
          code: 'missing_seed_slug',
          message: 'Las plantillas semilla requieren un slug estable.',
        ),
      );
    }

    if (template.slug != null &&
        template.slug!.isNotEmpty &&
        !_slugPattern.hasMatch(template.slug!)) {
      issues.add(
        TemplateIssue(
          path: 'slug',
          code: 'invalid_slug',
          message:
              'slug "${template.slug}" debe usar minúsculas, números, guiones o guiones bajos (2..64 caracteres).',
        ),
      );
    }

    if (template.currentVersion < 1) {
      issues.add(
        const TemplateIssue(
          path: 'current_version',
          code: 'invalid_version',
          message: 'current_version debe ser >= 1.',
        ),
      );
    }

    if (template.versions.isEmpty) {
      issues.add(
        const TemplateIssue(
          path: 'versions',
          code: 'empty_versions',
          message: 'La plantilla debe contener al menos una TemplateVersion.',
        ),
      );
      return issues;
    }

    final seenVersions = <int>{};
    for (var i = 0; i < template.versions.length; i++) {
      final v = template.versions[i];
      final prefix = 'versions[$i]';
      if (!seenVersions.add(v.version)) {
        issues.add(
          TemplateIssue(
            path: '$prefix.version',
            code: 'duplicate_version',
            message: 'Versión ${v.version} duplicada en la plantilla.',
          ),
        );
      }
      if (v.templateId != template.id) {
        issues.add(
          TemplateIssue(
            path: '$prefix.template_id',
            code: 'template_id_mismatch',
            message:
                'template_id "${v.templateId}" no coincide con "${template.id}".',
          ),
        );
      }
      for (final sub in validateVersion(v)) {
        issues.add(
          TemplateIssue(
            path: '$prefix.${sub.path}',
            code: sub.code,
            message: sub.message,
          ),
        );
      }
    }

    if (!seenVersions.contains(template.currentVersion)) {
      issues.add(
        TemplateIssue(
          path: 'current_version',
          code: 'missing_current_version',
          message:
              'current_version=${template.currentVersion} no existe en versions[].',
        ),
      );
    }

    return issues;
  }

  /// Valida un snapshot [TemplateVersion] contra el Contrato `v1`.
  List<TemplateIssue> validateVersion(TemplateVersion version) {
    final issues = <TemplateIssue>[];

    if (version.contractVersion != kTemplateContractVersionV1 &&
        version.contractVersion != kTemplateContractVersion) {
      issues.add(
        TemplateIssue(
          path: 'contract_version',
          code: 'unsupported_contract_version',
          message:
              'contract_version=${version.contractVersion} no soportado; se esperaba $kTemplateContractVersionV1 o $kTemplateContractVersion.',
        ),
      );
    }
    if (version.id.isEmpty) {
      issues.add(
        const TemplateIssue(
          path: 'id',
          code: 'empty_id',
          message: 'El id de TemplateVersion es obligatorio.',
        ),
      );
    }
    if (version.templateId.isEmpty) {
      issues.add(
        const TemplateIssue(
          path: 'template_id',
          code: 'empty_template_id',
          message: 'template_id es obligatorio.',
        ),
      );
    }
    if (version.version < 1) {
      issues.add(
        const TemplateIssue(
          path: 'version',
          code: 'invalid_version',
          message: 'version debe ser >= 1.',
        ),
      );
    }
    if (version.title.trim().isEmpty) {
      issues.add(
        const TemplateIssue(
          path: 'title',
          code: 'empty_title',
          message: 'El título de la plantilla es obligatorio.',
        ),
      );
    }
    if (version.slug != null &&
        version.slug!.isNotEmpty &&
        !_slugPattern.hasMatch(version.slug!)) {
      issues.add(
        TemplateIssue(
          path: 'slug',
          code: 'invalid_slug',
          message: 'slug "${version.slug}" tiene formato inválido.',
        ),
      );
    }

    final sectionKeys = <String>{};
    for (var i = 0; i < version.sections.length; i++) {
      final sec = version.sections[i];
      final path = 'sections[$i]';
      if (!_keyPattern.hasMatch(sec.key)) {
        issues.add(
          TemplateIssue(
            path: '$path.key',
            code: 'invalid_key',
            message: 'Clave de sección inválida: "${sec.key}".',
          ),
        );
      } else if (!sectionKeys.add(sec.key)) {
        issues.add(
          TemplateIssue(
            path: '$path.key',
            code: 'duplicate_section_key',
            message: 'Clave de sección duplicada: "${sec.key}".',
          ),
        );
      }
      if (sec.title.trim().isEmpty) {
        issues.add(
          TemplateIssue(
            path: '$path.title',
            code: 'empty_title',
            message: 'El título de la sección "${sec.key}" es obligatorio.',
          ),
        );
      }
      if (sec.order < 0) {
        issues.add(
          TemplateIssue(
            path: '$path.order',
            code: 'invalid_order',
            message: 'order de sección debe ser >= 0.',
          ),
        );
      }
    }

    if (version.fields.isEmpty) {
      issues.add(
        const TemplateIssue(
          path: 'fields',
          code: 'empty_fields',
          message: 'La plantilla debe definir al menos un campo.',
        ),
      );
      return issues;
    }

    final fieldKeys = <String>{};
    for (var i = 0; i < version.fields.length; i++) {
      final field = version.fields[i];
      final path = 'fields[$i]';

      if (!_keyPattern.hasMatch(field.key)) {
        issues.add(
          TemplateIssue(
            path: '$path.key',
            code: 'invalid_key',
            message:
                'La clave de campo "${field.key}" debe ser snake_case (minúsculas, números y "_").',
          ),
        );
      } else if (!fieldKeys.add(field.key)) {
        issues.add(
          TemplateIssue(
            path: '$path.key',
            code: 'duplicate_field_key',
            message: 'La clave de campo "${field.key}" está duplicada.',
          ),
        );
      }

      if (field.label.trim().isEmpty) {
        issues.add(
          TemplateIssue(
            path: '$path.label',
            code: 'empty_label',
            message: 'La etiqueta del campo "${field.key}" es obligatoria.',
          ),
        );
      }

      if (field.order < 0) {
        issues.add(
          TemplateIssue(
            path: '$path.order',
            code: 'invalid_order',
            message: 'order del campo "${field.key}" debe ser >= 0.',
          ),
        );
      }

      if (field.sectionKey != null &&
          field.sectionKey!.isNotEmpty &&
          !sectionKeys.contains(field.sectionKey)) {
        issues.add(
          TemplateIssue(
            path: '$path.section_key',
            code: 'unknown_section_key',
            message:
                'section_key "${field.sectionKey}" no corresponde a ninguna sección declarada.',
          ),
        );
      }

      if (field.subtype != null && field.type != FieldType.text) {
        issues.add(
          TemplateIssue(
            path: '$path.subtype',
            code: 'invalid_subtype_for_type',
            message:
                'subtype "${field.subtype!.wireName}" solo es válido en campos de tipo "text".',
          ),
        );
      }

      _validateFieldOptions(field, path: path, issues: issues);
      _validateFieldRules(field, path: path, issues: issues);
      _validateDefaultValue(field, path: path, issues: issues);
    }

    if (version.contractVersion >= kTemplateContractVersion) {
      _validateAnchors(
        version,
        fieldKeys: fieldKeys,
        sectionKeys: sectionKeys,
        issues: issues,
      );
      _validateLayout(
        version,
        fieldKeys: fieldKeys,
        sectionKeys: sectionKeys,
        issues: issues,
      );
      _validateSourceFields(version, issues: issues);
    }

    return issues;
  }

  void _validateAnchors(
    TemplateVersion version, {
    required Set<String> fieldKeys,
    required Set<String> sectionKeys,
    required List<TemplateIssue> issues,
  }) {
    if (version.anchors.length > 500) {
      issues.add(
        const TemplateIssue(
          path: 'anchors',
          code: 'too_many_anchors',
          message: 'Una plantilla no puede tener más de 500 anclas.',
        ),
      );
    }

    final seenIds = <String>{};
    for (var i = 0; i < version.anchors.length; i++) {
      final anchor = version.anchors[i];
      final path = 'anchors[$i]';

      if (anchor.id.trim().isEmpty) {
        issues.add(
          TemplateIssue(
            path: '$path.id',
            code: 'empty_anchor_id',
            message: 'El id del ancla es obligatorio.',
          ),
        );
      } else if (!seenIds.add(anchor.id)) {
        issues.add(
          TemplateIssue(
            path: '$path.id',
            code: 'duplicate_anchor_id',
            message: 'El id de ancla "${anchor.id}" está duplicado.',
          ),
        );
      }

      if (!anchor.hasExactlyOneTarget) {
        issues.add(
          TemplateIssue(
            path: path,
            code: 'anchor_target_required',
            message:
                'El ancla debe declarar exactamente uno de field_key o section_key.',
          ),
        );
      }
      if (anchor.hasFieldTarget && !fieldKeys.contains(anchor.fieldKey)) {
        issues.add(
          TemplateIssue(
            path: '$path.field_key',
            code: 'unknown_anchor_field',
            message:
                'field_key "${anchor.fieldKey}" no existe en la plantilla.',
          ),
        );
      }
      if (anchor.hasSectionTarget &&
          !sectionKeys.contains(anchor.sectionKey)) {
        issues.add(
          TemplateIssue(
            path: '$path.section_key',
            code: 'unknown_anchor_section',
            message:
                'section_key "${anchor.sectionKey}" no existe en la plantilla.',
          ),
        );
      }

      if (!anchor.bbox.isValid) {
        issues.add(
          TemplateIssue(
            path: '$path.bbox',
            code: 'invalid_bbox',
            message:
                'bbox debe estar normalizado 0..1, con w/h > 0 y sin salir de la página.',
          ),
        );
      }
      if (anchor.page < 1) {
        issues.add(
          TemplateIssue(
            path: '$path.page',
            code: 'invalid_page',
            message: 'page debe ser >= 1.',
          ),
        );
      }
      if (anchor.order < 0) {
        issues.add(
          TemplateIssue(
            path: '$path.order',
            code: 'invalid_order',
            message: 'order del ancla debe ser >= 0.',
          ),
        );
      }
      final example = anchor.exampleText;
      if (example != null && example.length > 4000) {
        issues.add(
          TemplateIssue(
            path: '$path.example_text',
            code: 'example_text_too_long',
            message: 'example_text no puede superar 4.000 caracteres.',
          ),
        );
      }
      final vectorRef = anchor.vectorRef;
      if (vectorRef != null && vectorRef.length > 256) {
        issues.add(
          TemplateIssue(
            path: '$path.vector_ref',
            code: 'vector_ref_too_long',
            message: 'vector_ref no puede superar 256 caracteres.',
          ),
        );
      }
    }
  }

  void _validateLayout(
    TemplateVersion version, {
    required Set<String> fieldKeys,
    required Set<String> sectionKeys,
    required List<TemplateIssue> issues,
  }) {
    final layout = version.layout;
    if (layout.page.marginsMm < 0 || layout.page.marginsMm > 50) {
      issues.add(
        const TemplateIssue(
          path: 'layout.page.margins_mm',
          code: 'invalid_margins',
          message: 'margins_mm debe estar entre 0 y 50.',
        ),
      );
    }

    for (final key in layout.fieldColors.keys) {
      if (!fieldKeys.contains(key)) {
        issues.add(
          TemplateIssue(
            path: 'layout.field_colors[$key]',
            code: 'unknown_color_field',
            message: 'field_colors referencia un campo inexistente: "$key".',
          ),
        );
      }
    }

    if (layout.sectionOrder.isNotEmpty) {
      final seen = <String>{};
      for (var i = 0; i < layout.sectionOrder.length; i++) {
        final key = layout.sectionOrder[i];
        if (!seen.add(key)) {
          issues.add(
            TemplateIssue(
              path: 'layout.section_order[$i]',
              code: 'duplicate_section_order',
              message: 'section_order contiene la sección duplicada "$key".',
            ),
          );
        }
        if (!sectionKeys.contains(key)) {
          issues.add(
            TemplateIssue(
              path: 'layout.section_order[$i]',
              code: 'unknown_section_order',
              message: 'section_order referencia una sección inexistente: "$key".',
            ),
          );
        }
      }
      for (final key in sectionKeys) {
        if (!seen.contains(key)) {
          issues.add(
            TemplateIssue(
              path: 'layout.section_order',
              code: 'missing_section_order',
              message: 'section_order no incluye la sección "$key".',
            ),
          );
        }
      }
    }
  }

  void _validateSourceFields(
    TemplateVersion version,
    {required List<TemplateIssue> issues}) {
    final ref = version.sourceImageRef;
    if (ref != null && ref.isNotEmpty) {
      final valid = RegExp(r'^[A-Za-z0-9:_-]{1,256}$').hasMatch(ref) &&
          !ref.contains('/') &&
          !ref.contains('\\') &&
          !ref.toLowerCase().startsWith('http') &&
          !ref.toLowerCase().startsWith('file:');
      if (!valid) {
        issues.add(
          const TemplateIssue(
            path: 'source_image_ref',
            code: 'invalid_source_image_ref',
            message:
                'source_image_ref debe ser una referencia local opaca, nunca una URL o ruta.',
          ),
        );
      }
    }
    final text = version.sourceText;
    if (text != null && text.length > 20000) {
      issues.add(
        const TemplateIssue(
          path: 'source_text',
          code: 'source_text_too_long',
          message: 'source_text no puede superar 20.000 caracteres.',
        ),
      );
    }
  }

  void validateVersionOrThrow(TemplateVersion version) {
    final issues = validateVersion(version);
    if (issues.isNotEmpty) throw TemplateValidationException(issues);
  }

  void validateTemplateOrThrow(Template template) {
    final issues = validateTemplate(template);
    if (issues.isNotEmpty) throw TemplateValidationException(issues);
  }

  void _validateFieldOptions(
    FieldDefinition field, {
    required String path,
    required List<TemplateIssue> issues,
  }) {
    final expectsOptions = field.type == FieldType.select ||
        field.type == FieldType.multiselect;
    if (!expectsOptions) {
      if (field.options.isNotEmpty) {
        issues.add(
          TemplateIssue(
            path: '$path.options',
            code: 'unexpected_options',
            message:
                'options solo aplica a campos select o multiselect (campo "${field.key}").',
          ),
        );
      }
      return;
    }

    if (field.options.length < 2) {
      issues.add(
        TemplateIssue(
          path: '$path.options',
          code: 'insufficient_options',
          message:
              'El campo "${field.key}" (${field.type.wireName}) requiere al menos 2 opciones.',
        ),
      );
    }
    final values = <String>{};
    for (var i = 0; i < field.options.length; i++) {
      final opt = field.options[i];
      if (opt.value.isEmpty) {
        issues.add(
          TemplateIssue(
            path: '$path.options[$i].value',
            code: 'empty_option_value',
            message: 'El valor de una opción no puede estar vacío.',
          ),
        );
      } else if (!values.add(opt.value)) {
        issues.add(
          TemplateIssue(
            path: '$path.options[$i].value',
            code: 'duplicate_option_value',
            message: 'Opción duplicada "${opt.value}" en campo "${field.key}".',
          ),
        );
      }
      if (opt.label.isEmpty) {
        issues.add(
          TemplateIssue(
            path: '$path.options[$i].label',
            code: 'empty_option_label',
            message:
                'La etiqueta de la opción "${opt.value}" en "${field.key}" es obligatoria.',
          ),
        );
      }
    }
  }

  void _validateFieldRules(
    FieldDefinition field, {
    required String path,
    required List<TemplateIssue> issues,
  }) {
    final v = field.validation;
    if (v == null) return;

    if (v.min != null && v.max != null && v.min! > v.max!) {
      issues.add(
        TemplateIssue(
          path: '$path.validation',
          code: 'invalid_range',
          message: 'validation.min (${v.min}) no puede ser mayor que max (${v.max}).',
        ),
      );
    }
    if (v.maxLength != null && v.maxLength! < 1) {
      issues.add(
        TemplateIssue(
          path: '$path.validation.max_length',
          code: 'invalid_max_length',
          message: 'validation.max_length debe ser >= 1.',
        ),
      );
    }
    if ((v.min != null || v.max != null || v.integer) &&
        field.type != FieldType.number) {
      issues.add(
        TemplateIssue(
          path: '$path.validation',
          code: 'numeric_rule_on_non_number',
          message:
              'min/max/integer solo aplican a campos de tipo "number" (campo "${field.key}").',
        ),
      );
    }
    if (v.pattern != null && v.pattern!.isNotEmpty) {
      try {
        RegExp(v.pattern!);
      } on FormatException {
        issues.add(
          TemplateIssue(
            path: '$path.validation.pattern',
            code: 'invalid_regex',
            message:
                'Expresión regular inválida en validation.pattern del campo "${field.key}".',
          ),
        );
      }
    }
  }

  void _validateDefaultValue(
    FieldDefinition field, {
    required String path,
    required List<TemplateIssue> issues,
  }) {
    if (field.defaultValue == null) return;
    final err = NoteValidator.validateTypedValue(field, field.defaultValue);
    if (err != null) {
      issues.add(
        TemplateIssue(
          path: '$path.default_value',
          code: 'invalid_default_value',
          message: 'default_value inválido para "${field.key}": ${err.message}',
        ),
      );
    }
  }

  /// Verifica estrictamente una fecha calendario `YYYY-MM-DD`.
  static bool isValidIsoDate(String raw) {
    final match = _isoDatePattern.firstMatch(raw.trim());
    if (match == null) return false;
    final y = int.parse(match.group(1)!);
    final m = int.parse(match.group(2)!);
    final d = int.parse(match.group(3)!);
    final utc = DateTime.utc(y, m, d);
    return utc.year == y && utc.month == m && utc.day == d;
  }

  /// Verifica estrictamente una fecha-hora ISO `YYYY-MM-DDTHH:mm(:ss)?(Z|±HH:MM)?`.
  static bool isValidIsoDateTime(String raw) {
    final match = _isoDateTimePattern.firstMatch(raw.trim());
    if (match == null) return false;
    final y = int.parse(match.group(1)!);
    final m = int.parse(match.group(2)!);
    final d = int.parse(match.group(3)!);
    final hh = int.parse(match.group(4)!);
    final mm = int.parse(match.group(5)!);
    final ss = match.group(6) != null ? int.parse(match.group(6)!) : 0;
    if (hh > 23 || mm > 59 || ss > 59) return false;
    final utc = DateTime.utc(y, m, d);
    return utc.year == y && utc.month == m && utc.day == d;
  }
}

/// Validador de [Note] contra su [TemplateVersion] exacta.
class NoteValidator {
  const NoteValidator();

  /// Valida [note] frente a [version].
  ///
  /// - En estado [NoteStatus.draft], los campos `required` ausentes no bloquean
  ///   el guardado (solo se validan tipos/rangos de los valores ya presentes).
  /// - En estado [NoteStatus.finalized], todos los campos `required` deben estar
  ///   presentes y con valor no vacío.
  List<TemplateIssue> validateNote(Note note, TemplateVersion version) {
    final issues = <TemplateIssue>[];

    if (note.id.isEmpty) {
      issues.add(
        const TemplateIssue(
          path: 'id',
          code: 'empty_id',
          message: 'El id de la nota es obligatorio.',
        ),
      );
    }
    if (note.patientId.trim().isEmpty) {
      issues.add(
        const TemplateIssue(
          path: 'patient_id',
          code: 'empty_patient_id',
          message: 'La nota debe pertenecer a un paciente.',
        ),
      );
    }
    if (note.title.trim().isEmpty) {
      issues.add(
        const TemplateIssue(
          path: 'title',
          code: 'empty_title',
          message: 'El título de la nota es obligatorio.',
        ),
      );
    }
    if (note.templateId != version.templateId) {
      issues.add(
        TemplateIssue(
          path: 'template_id',
          code: 'template_id_mismatch',
          message:
              'La nota referencia template_id="${note.templateId}" pero la versión corresponde a "${version.templateId}".',
        ),
      );
    }
    if (note.templateVersion != version.version) {
      issues.add(
        TemplateIssue(
          path: 'template_version',
          code: 'template_version_mismatch',
          message:
              'La nota fue creada con versión ${note.templateVersion}, pero se validó contra versión ${version.version}.',
        ),
      );
    }

    final fieldsByKey = {for (final f in version.fields) f.key: f};
    final valuesByKey = <String, NoteFieldValue>{};

    for (var i = 0; i < note.values.length; i++) {
      final item = note.values[i];
      final path = 'values[${item.fieldKey}]';
      if (valuesByKey.containsKey(item.fieldKey)) {
        issues.add(
          TemplateIssue(
            path: path,
            code: 'duplicate_field_value',
            message: 'Valor duplicado para el campo "${item.fieldKey}".',
          ),
        );
        continue;
      }
      valuesByKey[item.fieldKey] = item;

      final spec = fieldsByKey[item.fieldKey];
      if (spec == null) {
        issues.add(
          TemplateIssue(
            path: path,
            code: 'unknown_field_key',
            message:
                'El campo "${item.fieldKey}" no existe en la versión ${version.version} de la plantilla.',
          ),
        );
        continue;
      }

      if (item.fieldType != spec.type) {
        issues.add(
          TemplateIssue(
            path: '$path.field_type',
            code: 'field_type_mismatch',
            message:
                'Tipo "${item.fieldType.wireName}" no coincide con "${spec.type.wireName}" para "${spec.key}".',
          ),
        );
        continue;
      }

      if (item.value != null && !_isEmptyValue(item.value)) {
        final err = validateTypedValue(spec, item.value);
        if (err != null) {
          issues.add(err);
        }
      }
    }

    if (note.status == NoteStatus.finalized) {
      for (final spec in version.fields) {
        if (!spec.required) continue;
        final item = valuesByKey[spec.key];
        if (item == null || item.value == null || _isEmptyValue(item.value)) {
          issues.add(
            TemplateIssue(
              path: 'values[${spec.key}]',
              code: 'required_field_missing',
              message:
                  'El campo obligatorio "${spec.label}" debe completarse antes de finalizar la nota.',
            ),
          );
        }
      }
    }

    return issues;
  }

  /// Valida un valor individual contra su [FieldDefinition].
  static TemplateIssue? validateTypedValue(
    FieldDefinition spec,
    Object? value,
  ) {
    final path = 'values[${spec.key}]';
    switch (spec.type) {
      case FieldType.text:
      case FieldType.multiline:
        if (value is! String) {
          return TemplateIssue(
            path: path,
            code: 'invalid_type',
            message: '${spec.label} debe ser texto.',
          );
        }
        final maxLen = spec.validation?.maxLength;
        if (maxLen != null && value.length > maxLen) {
          return TemplateIssue(
            path: path,
            code: 'max_length_exceeded',
            message: '${spec.label} supera el máximo de $maxLen caracteres.',
          );
        }
        final pattern = spec.validation?.pattern;
        if (pattern != null &&
            pattern.isNotEmpty &&
            !RegExp(pattern).hasMatch(value)) {
          return TemplateIssue(
            path: path,
            code: 'pattern_mismatch',
            message: '${spec.label} no cumple el formato esperado.',
          );
        }
        return null;

      case FieldType.number:
        if (value is! num || !value.isFinite) {
          return TemplateIssue(
            path: path,
            code: 'invalid_type',
            message: '${spec.label} debe ser un número válido.',
          );
        }
        final numVal = value.toDouble();
        if (spec.validation?.integer == true &&
            numVal != numVal.truncateToDouble()) {
          return TemplateIssue(
            path: path,
            code: 'integer_required',
            message: '${spec.label} debe ser un número entero.',
          );
        }
        final min = spec.validation?.min;
        if (min != null && numVal < min) {
          return TemplateIssue(
            path: path,
            code: 'below_min',
            message: '${spec.label} debe ser mayor o igual a $min.',
          );
        }
        final max = spec.validation?.max;
        if (max != null && numVal > max) {
          return TemplateIssue(
            path: path,
            code: 'above_max',
            message: '${spec.label} debe ser menor o igual a $max.',
          );
        }
        return null;

      case FieldType.date:
        if (value is! String || !TemplateValidator.isValidIsoDate(value)) {
          return TemplateIssue(
            path: path,
            code: 'invalid_date',
            message: '${spec.label} debe tener formato válido YYYY-MM-DD.',
          );
        }
        return null;

      case FieldType.datetime:
        if (value is! String || !TemplateValidator.isValidIsoDateTime(value)) {
          return TemplateIssue(
            path: path,
            code: 'invalid_datetime',
            message:
                '${spec.label} debe tener formato válido YYYY-MM-DDTHH:mm.',
          );
        }
        return null;

      case FieldType.boolean:
        if (value is! bool) {
          return TemplateIssue(
            path: path,
            code: 'invalid_type',
            message: '${spec.label} debe ser verdadero o falso.',
          );
        }
        return null;

      case FieldType.select:
        if (value is! String) {
          return TemplateIssue(
            path: path,
            code: 'invalid_type',
            message: '${spec.label} debe seleccionar una opción válida.',
          );
        }
        final allowed = spec.options.map((o) => o.value).toSet();
        if (!allowed.contains(value)) {
          return TemplateIssue(
            path: path,
            code: 'invalid_option',
            message: 'Opción "$value" no válida para ${spec.label}.',
          );
        }
        return null;

      case FieldType.multiselect:
        if (value is! List) {
          return TemplateIssue(
            path: path,
            code: 'invalid_type',
            message: '${spec.label} debe ser una lista de opciones válidas.',
          );
        }
        final allowed = spec.options.map((o) => o.value).toSet();
        for (final item in value) {
          if (item is! String || !allowed.contains(item)) {
            return TemplateIssue(
              path: path,
              code: 'invalid_option',
              message: 'Opción "$item" no válida para ${spec.label}.',
            );
          }
        }
        return null;
    }
  }

  static bool _isEmptyValue(Object? value) {
    if (value == null) return true;
    if (value is String) return value.trim().isEmpty;
    if (value is List) return value.isEmpty;
    return false;
  }
}
