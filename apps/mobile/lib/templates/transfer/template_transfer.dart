import 'dart:convert';

import '../../templates/models/template_models.dart';
import '../../templates/validation/template_validator.dart';
import '../../features/templates/template_editor_helpers.dart';

/// Importación/exportación JSON de plantillas con compatibilidad v1 → v2.
class TemplateTransferService {
  const TemplateTransferService({
    this.validator = const TemplateValidator(),
  });

  final TemplateValidator validator;

  /// Exporta siempre en contrato v2, aunque la plantilla sea histórica v1.
  String exportTemplate(Template template, {bool pretty = true}) {
    final migrated = template.migratedToV2();
    validator.validateTemplateOrThrow(migrated);
    return migrated.toJsonString(pretty: pretty);
  }

  /// Parsea un JSON de plantilla completa o de una `TemplateVersion` suelta.
  ///
  /// - Migra todas las versiones a contrato v2.
  /// - Si el JSON es una versión suelta, la envuelve en una `Template` de usuario.
  Template parseImport(String rawJson) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('El JSON debe ser un objeto raíz.');
    }

    final Template parsed;
    if (decoded.containsKey('versions')) {
      parsed = Template.fromJson(decoded).migratedToV2();
    } else if (decoded.containsKey('template_id') &&
        decoded.containsKey('version') &&
        decoded.containsKey('fields')) {
      final version = TemplateVersion.fromJson(decoded).migratedToV2();
      final now = DateTime.now().toUtc();
      parsed = Template(
        id: version.templateId,
        slug: version.slug,
        origin: TemplateOrigin.user,
        currentVersion: version.version,
        createdAt: now,
        updatedAt: now,
        versions: [version],
      );
    } else {
      throw const FormatException(
        'El JSON no es una plantilla ni una versión de plantilla.',
      );
    }

    validator.validateTemplateOrThrow(parsed);
    return parsed;
  }

  /// Crea una copia importable con IDs nuevos y sin slug para evitar colisiones.
  Template cloneWithNewIds(
    Template source, {
    DateTime? now,
    String Function()? templateIdGenerator,
    String Function(String templateId, int version)? versionIdGenerator,
  }) {
    final ts = (now ?? DateTime.now()).toUtc();
    final newId = (templateIdGenerator ?? generateUserTemplateId)();
    final nextVersionId = versionIdGenerator ??
        (templateId, version) => generateTemplateVersionId(templateId, version);
    final versions = [
      for (final version in source.versions)
        version.copyWith(
          id: nextVersionId(newId, version.version),
          templateId: newId,
          slug: null,
          version: version.version,
          createdAt: version.createdAt,
        ),
    ];
    final cloned = Template(
      id: newId,
      slug: null,
      origin: TemplateOrigin.user,
      currentVersion: source.currentVersion,
      revision: 0,
      createdAt: ts,
      updatedAt: ts,
      versions: versions,
    );
    validator.validateTemplateOrThrow(cloned);
    return cloned;
  }
}

/// Tipo de colisión detectado al importar.
enum TemplateImportConflict { none, sameId, sameSlug }

/// Resultado de comprobar una importación contra el registro actual.
class TemplateImportCheck {
  const TemplateImportCheck({
    required this.template,
    required this.conflict,
    this.existing,
  });

  final Template template;
  final TemplateImportConflict conflict;
  final Template? existing;

  bool get hasConflict => conflict != TemplateImportConflict.none;
  bool get canOverwrite =>
      conflict == TemplateImportConflict.sameId &&
      existing != null &&
      existing!.origin == TemplateOrigin.user;
}
