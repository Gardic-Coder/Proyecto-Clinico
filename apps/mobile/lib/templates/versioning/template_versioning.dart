import 'package:flutter/foundation.dart';

import '../models/field_definition.dart';
import '../models/section_definition.dart';
import '../models/template_models.dart';
import '../validation/template_validator.dart';

/// Resultado de aplicar una edición sobre una [Template].
class TemplateEditOutcome {
  const TemplateEditOutcome({
    required this.template,
    required this.createdNewVersion,
  });

  final Template template;

  /// `true` cuando se aplicó Copy-on-Write (`version + 1`).
  final bool createdNewVersion;
}

/// Reglas puras de versionado Copy-on-Write para plantillas (ADR 0006 §2.3).
///
/// - Si la plantilla **no** tiene notas asociadas, la edición actualiza la
///   versión actual in-place.
/// - Si la plantilla **ya** tiene notas asociadas y existe un cambio estructural
///   (campos/secciones añadidos, eliminados, reordenados, o cambio de tipo,
///   opciones, obligatoriedad o validación), se crea una nueva `TemplateVersion`
///   inmutable con `version + 1` preservando íntegramente el historial.
class TemplateVersioningService {
  const TemplateVersioningService({
    this.validator = const TemplateValidator(),
  });

  final TemplateValidator validator;

  /// Detecta si entre [current] y [candidate] hay cambios estructurales que
  /// podrían afectar la interpretación o validación de notas históricas.
  bool hasStructuralChanges(
    TemplateVersion current,
    TemplateVersion candidate,
  ) {
    if (!listEquals(current.anchors, candidate.anchors)) return true;
    if (current.layout != candidate.layout) return true;
    if (current.sourceImageRef != candidate.sourceImageRef) return true;
    if (current.sourceText != candidate.sourceText) return true;

    final curSections = current.orderedSections;
    final nextSections = candidate.orderedSections;
    if (curSections.length != nextSections.length) return true;
    for (var i = 0; i < curSections.length; i++) {
      if (_sectionStructurallyDiffers(curSections[i], nextSections[i])) {
        return true;
      }
    }

    final curFields = current.orderedFields;
    final nextFields = candidate.orderedFields;
    if (curFields.length != nextFields.length) return true;
    for (var i = 0; i < curFields.length; i++) {
      if (_fieldStructurallyDiffers(curFields[i], nextFields[i])) {
        return true;
      }
    }
    return false;
  }

  /// Aplica una edición sobre [template] respetando Copy-on-Write.
  TemplateEditOutcome applyEdit({
    required Template template,
    required TemplateVersion editedDraft,
    required bool hasAssociatedNotes,
    required String newVersionId,
    DateTime? now,
  }) {
    final active = template.activeVersion;
    if (active == null) {
      throw StateError(
        'La plantilla "${template.id}" no tiene versión activa (${template.currentVersion}).',
      );
    }

    final ts = (now ?? DateTime.now()).toUtc();
    final structural = hasStructuralChanges(active, editedDraft);
    final mustForkVersion = hasAssociatedNotes && structural;

    final Template updated;
    if (mustForkVersion) {
      final nextVersionNumber = template.currentVersion + 1;
      final forked = editedDraft.copyWith(
        id: newVersionId,
        templateId: template.id,
        slug: template.slug,
        version: nextVersionNumber,
        createdAt: ts,
      );
      updated = template.copyWith(
        currentVersion: nextVersionNumber,
        updatedAt: ts,
        revision: template.revision + 1,
        versions: [...template.versions, forked],
      );
    } else {
      final updatedActive = editedDraft.copyWith(
        id: active.id,
        templateId: template.id,
        slug: template.slug,
        version: active.version,
        createdAt: active.createdAt,
      );
      final replacedVersions = [
        for (final v in template.versions)
          if (v.version == active.version) updatedActive else v,
      ];
      updated = template.copyWith(
        updatedAt: ts,
        revision: template.revision + 1,
        versions: replacedVersions,
      );
    }

    validator.validateTemplateOrThrow(updated);
    return TemplateEditOutcome(
      template: updated,
      createdNewVersion: mustForkVersion,
    );
  }

  /// Actualiza una plantilla semilla (`origin: seed`) añadiendo una nueva
  /// versión sin sobrescribir versiones históricas referenciadas por notas.
  TemplateEditOutcome upgradeSeedTemplate({
    required Template existing,
    required TemplateVersion incomingSeedVersion,
    required String newVersionId,
    DateTime? now,
  }) {
    if (existing.origin != TemplateOrigin.seed) {
      throw StateError(
        'upgradeSeedTemplate solo aplica a plantillas con origin=seed.',
      );
    }
    final active = existing.activeVersion;
    if (active == null) {
      throw StateError(
        'La plantilla semilla "${existing.id}" no tiene versión activa.',
      );
    }

    final changed = hasStructuralChanges(active, incomingSeedVersion) ||
        active.title != incomingSeedVersion.title ||
        active.description != incomingSeedVersion.description ||
        _fieldLabelsOrDescriptionsDiffer(active, incomingSeedVersion);

    if (!changed) {
      return TemplateEditOutcome(
        template: existing,
        createdNewVersion: false,
      );
    }

    final ts = (now ?? DateTime.now()).toUtc();
    final nextVersionNumber = existing.currentVersion + 1;
    final nextVersion = incomingSeedVersion.copyWith(
      id: newVersionId,
      templateId: existing.id,
      slug: existing.slug,
      version: nextVersionNumber,
      createdAt: ts,
    );
    final updated = existing.copyWith(
      currentVersion: nextVersionNumber,
      updatedAt: ts,
      revision: existing.revision + 1,
      versions: [...existing.versions, nextVersion],
    );
    validator.validateTemplateOrThrow(updated);
    return TemplateEditOutcome(
      template: updated,
      createdNewVersion: true,
    );
  }

  static bool _sectionStructurallyDiffers(
    SectionDefinition a,
    SectionDefinition b,
  ) =>
      a.key != b.key || a.order != b.order || a.style != b.style;

  static bool _fieldStructurallyDiffers(
    FieldDefinition a,
    FieldDefinition b,
  ) {
    if (a.key != b.key ||
        a.sectionKey != b.sectionKey ||
        a.order != b.order ||
        a.type != b.type ||
        a.subtype != b.subtype ||
        a.required != b.required ||
        a.unit != b.unit ||
        a.pii != b.pii ||
        a.validation != b.validation ||
        a.defaultValue != b.defaultValue) {
      return true;
    }
    if (a.options.length != b.options.length) return true;
    for (var i = 0; i < a.options.length; i++) {
      if (a.options[i].value != b.options[i].value) return true;
    }
    return false;
  }

  static bool _fieldLabelsOrDescriptionsDiffer(
    TemplateVersion a,
    TemplateVersion b,
  ) {
    final fa = a.orderedFields;
    final fb = b.orderedFields;
    if (fa.length != fb.length) return true;
    for (var i = 0; i < fa.length; i++) {
      if (fa[i] != fb[i]) return true;
    }
    return false;
  }
}
