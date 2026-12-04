import 'dart:convert';

import '../../ai/heuristic_field_mapper.dart';
import '../models/field_definition.dart';
import '../models/field_type.dart';
import '../models/template_models.dart';

/// Adaptador determinista que proyecta una [TemplateVersion] (Contrato `v1`) a:
///
/// 1. El esquema `mednexo-ml` (`src/mednexo_ml/synth/schema/template.schema.json`),
///    permitiendo entrenar y ejecutar el extractor schema-aware (#60/#67) sobre
///    cualquier plantilla semilla o creada por un usuario.
/// 2. El modelo ligero [TemplateSpec] del [HeuristicFieldMapper] (#9/#29).
abstract final class MlSchemaAdapter {
  /// Proyecta [version] al JSON exacto esperado por `Gardic-Coder/mednexo-ml`.
  static Map<String, dynamic> toMednexoMlSchema(
    TemplateVersion version, {
    String? templateIdOverride,
  }) {
    final rawId = templateIdOverride ?? version.slug ?? version.templateId;
    final normalizedId = _normalizeMlTemplateId(rawId);
    final name = version.title.trim().length >= 3
        ? version.title.trim()
        : 'Plantilla ${version.title.trim()}'.trim();

    final sectionsOut = <Map<String, dynamic>>[];

    for (final sec in version.orderedSections) {
      final secFields = version.fieldsForSection(sec.key);
      if (secFields.isEmpty) continue;
      sectionsOut.add({
        'section_id': sec.key,
        'title': sec.title,
        'style': sec.style.wireName,
        'fields': [for (final f in secFields) _projectFieldToMl(f)],
      });
    }

    // Campos sin sección se agrupan en una sección "general" para cumplir
    // `sections[].fields` requerido por el esquema de mednexo-ml.
    final unsectioned = version.fieldsForSection(null);
    if (unsectioned.isNotEmpty) {
      sectionsOut.add({
        'section_id': 'general',
        'title': 'General',
        'style': SectionStyle.narrative.wireName,
        'fields': [for (final f in unsectioned) _projectFieldToMl(f)],
      });
    }

    return {
      'template_id': normalizedId,
      'name': name,
      if (version.description != null && version.description!.trim().isNotEmpty)
        'description': version.description!.trim(),
      'version': '${version.version}.0',
      'language': version.language.isEmpty ? 'es' : version.language,
      'sections': sectionsOut,
    };
  }

  /// Serializa [toMednexoMlSchema] a JSON formateado.
  static String toMednexoMlJsonString(
    TemplateVersion version, {
    String? templateIdOverride,
    bool pretty = true,
  }) {
    final map = toMednexoMlSchema(
      version,
      templateIdOverride: templateIdOverride,
    );
    return pretty
        ? const JsonEncoder.withIndent('  ').convert(map)
        : jsonEncode(map);
  }

  /// Proyecta [version] a [TemplateSpec] para el mapeador heurístico on-device (#9/#29).
  static TemplateSpec toHeuristicTemplateSpec(TemplateVersion version) {
    final sectionMap = <String, String>{
      for (final s in version.orderedSections) s.key: s.title,
    };

    final fields = <TemplateFieldSpec>[
      for (final f in version.orderedFields)
        TemplateFieldSpec(
          key: f.key,
          label: f.label,
          type: _mapToHeuristicType(f.type),
          sectionKey: f.sectionKey,
          unit: f.unit,
          options: [
            for (final opt in f.options)
              FieldOptionSpec(
                value: opt.value,
                label: opt.label,
                synonyms: opt.synonyms,
              ),
          ],
          min: f.validation?.min,
          max: f.validation?.max,
          aiHints: f.aiHints,
        ),
    ];

    return TemplateSpec(
      id: version.slug ?? version.templateId,
      title: version.title,
      fields: fields,
      sections: sectionMap,
    );
  }

  static Map<String, dynamic> _projectFieldToMl(FieldDefinition field) {
    final mlType = switch (field.type) {
      FieldType.text =>
        field.subtype == FieldSubtype.identifier ? 'identifier' : 'text',
      FieldType.multiline => 'text',
      FieldType.number =>
        field.validation?.integer == true ? 'integer' : 'decimal',
      FieldType.date => 'date',
      FieldType.datetime => 'datetime',
      FieldType.select => 'enum',
      FieldType.multiselect => 'enum',
      FieldType.boolean => 'enum',
    };

    final rawDesc = (field.description ?? '').trim();
    final String description;
    if (rawDesc.length >= 3) {
      description = rawDesc;
    } else if (field.label.trim().length >= 3) {
      description = field.label.trim();
    } else {
      description = 'Campo ${field.label.trim()}';
    }

    List<String>? enumValues;
    if (field.type == FieldType.select || field.type == FieldType.multiselect) {
      enumValues = field.options.map((o) => o.value).toList(growable: false);
    } else if (field.type == FieldType.boolean) {
      enumValues = const ['true', 'false'];
    }

    return {
      'field_id': field.key,
      'label': field.label,
      'description': description,
      'type': mlType,
      'cardinality': field.cardinality.wireName,
      'required': field.required,
      if (enumValues != null && enumValues.isNotEmpty) 'enum': enumValues,
      if (field.pii) 'pii': true,
      if (field.unit != null && field.unit!.isNotEmpty) 'unit': field.unit,
    };
  }

  static TemplateFieldType _mapToHeuristicType(FieldType type) {
    return switch (type) {
      FieldType.text => TemplateFieldType.text,
      FieldType.multiline => TemplateFieldType.multiline,
      FieldType.number => TemplateFieldType.number,
      FieldType.date || FieldType.datetime => TemplateFieldType.date,
      FieldType.select => TemplateFieldType.select,
      FieldType.boolean => TemplateFieldType.boolean,
      FieldType.multiselect => TemplateFieldType.multiselect,
    };
  }

  /// Normaliza un identificador al patrón `^[a-z0-9][a-z0-9-]{2,63}$` de `mednexo-ml`.
  static String _normalizeMlTemplateId(String raw) {
    var s = raw
        .trim()
        .toLowerCase()
        .replaceAll('_', '-')
        .replaceAll(RegExp(r'[^a-z0-9-]'), '-')
        .replaceAll(RegExp(r'-+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    if (s.isEmpty) {
      s = 'tpl';
    }
    while (s.length < 3) {
      s = '$s-v';
    }
    if (s.length > 64) {
      s = s.substring(0, 64).replaceAll(RegExp(r'-+$'), '');
    }
    return s;
  }
}
