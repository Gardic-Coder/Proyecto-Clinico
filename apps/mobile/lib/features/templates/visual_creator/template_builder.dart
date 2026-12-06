import '../../ocr/box_editor/editable_box.dart';
import '../../../templates/models/field_definition.dart';
import '../../../templates/models/field_type.dart';
import '../../../templates/models/section_definition.dart';
import '../../../templates/models/template_anchor.dart';
import '../../../templates/models/template_layout.dart';
import '../../../templates/models/template_models.dart';
import '../../../templates/validation/template_validator.dart';
import '../template_editor_helpers.dart';
import 'template_reference_models.dart';

/// Error de composición de la plantilla con un mensaje accionable.
class TemplateBuildException implements Exception {
  const TemplateBuildException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Construye una plantilla de usuario a partir de secciones y cajas etiquetadas.
///
/// - Exige al menos 3 secciones (criterio del creador visual).
/// - Con [requireAnchors], cada sección debe tener al menos una caja.
/// - Guarda `box.text` como `TemplateAnchor.exampleText` y conserva el bbox
///   normalizado y la página.
/// - Crea un campo `multiline` por sección para que la plantilla pueda usarse
///   inmediatamente en una nota.
Template buildTemplateFromVisualReference({
  required String title,
  String? description,
  required List<TemplateSectionDraft> sections,
  required List<EditableBox> boxes,
  bool requireAnchors = true,
  String? sourceText,
  DateTime? now,
}) {
  final cleanTitle = title.trim();
  if (cleanTitle.isEmpty) {
    throw const TemplateBuildException('La plantilla necesita un título.');
  }
  if (sections.length < 3) {
    throw const TemplateBuildException(
      'Añade al menos 3 secciones para crear la plantilla.',
    );
  }

  final normalizedSections = <SectionDefinition>[];
  final usedKeys = <String>{};
  for (var i = 0; i < sections.length; i++) {
    final draft = sections[i];
    final cleanTitleSection = draft.title.trim();
    if (cleanTitleSection.isEmpty) {
      throw const TemplateBuildException(
        'Todas las secciones necesitan un nombre.',
      );
    }
    final key = draft.key.trim().isEmpty
        ? slugifyTemplateKey(
            cleanTitleSection,
            existingKeys: usedKeys,
            fallbackPrefix: 'seccion',
          )
        : draft.key.trim();
    if (!usedKeys.add(key)) {
      throw TemplateBuildException('La clave de sección "$key" está repetida.');
    }
    normalizedSections.add(
      SectionDefinition(
        key: key,
        title: cleanTitleSection,
        order: i + 1,
      ),
    );
  }

  final sectionKeys = normalizedSections.map((s) => s.key).toSet();
  final anchors = <TemplateAnchor>[];
  final examplesBySection = <String, List<String>>{};
  var order = 1;

  for (final box in boxes) {
    final sectionKey = box.sectionKey?.trim();
    if (sectionKey == null || !sectionKeys.contains(sectionKey)) continue;
    if (!box.bbox.isValid) continue;
    final example = box.text.trim();
    anchors.add(
      TemplateAnchor(
        id: 'anchor_$order',
        sectionKey: sectionKey,
        bbox: box.bbox,
        page: box.page + 1,
        exampleText: example.isEmpty ? null : example,
        order: order,
      ),
    );
    if (example.isNotEmpty) {
      examplesBySection.putIfAbsent(sectionKey, () => []).add(example);
    }
    order++;
  }

  if (requireAnchors) {
    for (final section in normalizedSections) {
      final count = anchors.where((a) => a.sectionKey == section.key).length;
      if (count == 0) {
        throw TemplateBuildException(
          'Etiqueta al menos un recuadro para la sección "${section.title}".',
        );
      }
    }
  }

  final timestamp = (now ?? DateTime.now()).toUtc();
  if (anchors.isEmpty && !requireAnchors) {
    // El creador desde texto no necesita anclas espaciales.
  }

  final fields = <FieldDefinition>[
    for (var i = 0; i < normalizedSections.length; i++)
      FieldDefinition(
        key: normalizedSections[i].key,
        label: normalizedSections[i].title,
        order: i + 1,
        type: FieldType.multiline,
        sectionKey: normalizedSections[i].key,
        description: 'Sección importada de una referencia visual.',
        placeholder: _firstExample(examplesBySection[normalizedSections[i].key]),
      ),
  ];

  final templateId = generateUserTemplateId();
  final version = TemplateVersion(
    id: generateTemplateVersionId(templateId, 1),
    templateId: templateId,
    version: 1,
    contractVersion: kTemplateContractVersion,
    title: cleanTitle,
    description:
        (description ?? '').trim().isEmpty ? null : description!.trim(),
    sections: normalizedSections,
    fields: fields,
    anchors: anchors,
    layout: TemplateLayout.defaults,
    sourceText: (sourceText ?? '').trim().isEmpty ? null : sourceText!.trim(),
    createdAt: timestamp,
  );

  final template = Template(
    id: templateId,
    origin: TemplateOrigin.user,
    currentVersion: 1,
    createdAt: timestamp,
    updatedAt: timestamp,
    versions: [version],
  );

  final issues = const TemplateValidator().validateTemplate(template);
  if (issues.isNotEmpty) {
    throw TemplateBuildException(issues.first.message);
  }
  return template;
}

String? _firstExample(List<String>? values) {
  if (values == null || values.isEmpty) return null;
  final text = values.first;
  return text.length <= 140 ? text : '${text.substring(0, 137)}…';
}
