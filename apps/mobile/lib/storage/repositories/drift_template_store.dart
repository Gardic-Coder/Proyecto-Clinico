import 'dart:convert';

import 'package:drift/drift.dart';

import '../../templates/models/field_definition.dart';
import '../../templates/models/section_definition.dart';
import '../../templates/models/template_anchor.dart';
import '../../templates/models/template_layout.dart';
import '../../templates/models/template_models.dart';
import '../../templates/registry/template_store.dart';
import '../../templates/versioning/template_versioning.dart';
import '../mednexo_database.dart';
import '../storage_exceptions.dart';
import '../uuid_v7.dart';

/// Implementación cifrada de [TemplateStore] y repositorio de plantillas sobre
/// [MedNexoDatabase] (`Drift` + SQLCipher v4).
///
/// Además de cumplir el contrato [TemplateStore] para plantillas personalizadas
/// (`origin = 'user'`), gestiona la sincronización idempotente de plantillas
/// semilla (`origin = 'seed'`) y consultas de referencias para Copy-on-Write
/// (`hasAssociatedNotes`), preservando la integridad referencial `notes -> template_versions`.
class DriftTemplateStore implements TemplateStore {
  DriftTemplateStore(this.db);

  final MedNexoDatabase db;

  @override
  Future<List<Template>> loadUserTemplates() =>
      loadTemplates(origin: TemplateOrigin.user, includeArchived: true);

  @override
  Future<void> saveUserTemplate(Template template) async {
    final normalized = template.copyWith(origin: TemplateOrigin.user);
    await _saveTemplateInternal(normalized);
  }

  @override
  Future<bool> deleteUserTemplate(String id) async {
    final existing = await getTemplateById(id);
    if (existing == null) return false;
    if (existing.origin != TemplateOrigin.user) {
      throw StorageException(
        'No se puede eliminar la plantilla semilla "$id".',
      );
    }
    if (await hasAssociatedNotes(id)) {
      throw StorageException(
        'La plantilla "$id" tiene notas asociadas; archívala con archived_at en lugar de borrarla.',
      );
    }

    return db.transaction(() async {
      final deleted = await db.customUpdate(
        "DELETE FROM templates WHERE id = ? AND origin = 'user'",
        variables: [Variable<String>(id)],
      );
      return deleted > 0;
    });
  }

  /// Carga todas las plantillas (filtrables por origen y archivo) junto con
  /// su historial ordenado de [TemplateVersion].
  Future<List<Template>> loadTemplates({
    TemplateOrigin? origin,
    bool includeArchived = true,
  }) async {
    final clauses = <String>[];
    final vars = <Variable<Object>>[];
    if (origin != null) {
      clauses.add('origin = ?');
      vars.add(Variable<String>(origin.wireName));
    }
    if (!includeArchived) {
      clauses.add('archived_at IS NULL');
    }
    final where = clauses.isEmpty ? '' : 'WHERE ${clauses.join(' AND ')}';

    final templateRows = await db
        .customSelect(
          'SELECT * FROM templates $where ORDER BY created_at ASC, id ASC',
          variables: vars,
        )
        .get();

    if (templateRows.isEmpty) return const [];

    final templateIds =
        templateRows.map((row) => row.read<String>('id')).toList();
    final versionsByTemplate = await _loadVersionsByTemplateIds(templateIds);

    return templateRows
        .map(
          (row) => _hydrateTemplate(
            row,
            versionsByTemplate[row.read<String>('id')] ?? const [],
          ),
        )
        .toList(growable: false);
  }

  /// Obtiene una plantilla por ID con todas sus versiones históricas.
  Future<Template?> getTemplateById(String id) async {
    final rows = await db
        .customSelect(
          'SELECT * FROM templates WHERE id = ? LIMIT 1',
          variables: [Variable<String>(id)],
        )
        .get();
    if (rows.isEmpty) return null;

    final versionsMap = await _loadVersionsByTemplateIds([id]);
    return _hydrateTemplate(rows.first, versionsMap[id] ?? const []);
  }

  /// Recupera una versión histórica exacta `(templateId, version)` referenciada por una nota.
  Future<TemplateVersion?> getTemplateVersion(
    String templateId,
    int version,
  ) async {
    final rows = await db
        .customSelect(
          '''
          SELECT * FROM template_versions
          WHERE template_id = ? AND version = ?
          LIMIT 1
          ''',
          variables: [Variable<String>(templateId), Variable<int>(version)],
        )
        .get();
    if (rows.isEmpty) return null;
    return _hydrateVersion(rows.first);
  }

  /// Indica si existen notas locales que referencian esta plantilla (o una versión exacta).
  Future<bool> hasAssociatedNotes(
    String templateId, {
    int? version,
    bool includeDeleted = true,
  }) async {
    final clauses = <String>['template_id = ?'];
    final vars = <Variable<Object>>[Variable<String>(templateId)];
    if (version != null) {
      clauses.add('template_version = ?');
      vars.add(Variable<int>(version));
    }
    if (!includeDeleted) {
      clauses.add('deleted_at IS NULL');
    }

    final rows = await db
        .customSelect(
          'SELECT 1 AS hit FROM notes WHERE ${clauses.join(' AND ')} LIMIT 1',
          variables: vars,
        )
        .get();
    return rows.isNotEmpty;
  }

  /// Sincroniza de forma idempotente plantillas semilla (`origin = 'seed'`) en
  /// la BD cifrada.
  ///
  /// - Si una plantilla semilla no existe aún en BD, la inserta completa.
  /// - Si ya existe y la definición del asset cambió, añade `version + 1` vía
  ///   [TemplateVersioningService.upgradeSeedTemplate] sin sobrescribir jamás
  ///   versiones previas referenciadas por notas históricas (ADR 0006 §2.3).
  Future<List<Template>> syncSeedTemplates(
    List<Template> incomingSeeds, {
    TemplateVersioningService versioning = const TemplateVersioningService(),
    String Function()? idGenerator,
    DateTime? now,
  }) async {
    final nextId = idGenerator ?? UuidV7.generate;
    final persisted = <Template>[];

    for (final rawSeed in incomingSeeds) {
      final seed = rawSeed.copyWith(origin: TemplateOrigin.seed);
      final incomingActive = seed.activeVersion;
      if (incomingActive == null) continue;

      final existing = await getTemplateById(seed.id);
      if (existing == null) {
        await _saveTemplateInternal(seed);
        persisted.add(seed);
        continue;
      }

      final outcome = versioning.upgradeSeedTemplate(
        existing: existing,
        incomingSeedVersion: incomingActive,
        newVersionId: nextId(),
        now: now,
      );
      if (outcome.createdNewVersion) {
        await _saveTemplateInternal(outcome.template);
      }
      persisted.add(outcome.template);
    }

    return List.unmodifiable(persisted);
  }

  Future<void> _saveTemplateInternal(Template template) async {
    await db.transaction(() async {
      await db.customStatement(
        '''
        INSERT INTO templates (
          id, slug, origin, current_version, archived_at, deleted_at,
          revision, created_at, updated_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
          slug = excluded.slug,
          origin = excluded.origin,
          current_version = excluded.current_version,
          archived_at = excluded.archived_at,
          deleted_at = excluded.deleted_at,
          revision = excluded.revision,
          updated_at = excluded.updated_at
        ''',
        [
          template.id,
          (template.slug == null || template.slug!.isEmpty)
              ? null
              : template.slug,
          template.origin.wireName,
          template.currentVersion,
          template.archivedAt?.toUtc().toIso8601String(),
          template.deletedAt?.toUtc().toIso8601String(),
          template.revision,
          template.createdAt.toUtc().toIso8601String(),
          template.updatedAt.toUtc().toIso8601String(),
        ],
      );

      for (final version in template.versions) {
        await db.customStatement(
          '''
          INSERT INTO template_versions (
            id,
            template_id,
            version,
            contract_version,
            slug,
            language,
            title,
            description,
            sections_json,
            fields_json,
            anchors_json,
            layout_json,
            source_image_ref,
            source_text,
            created_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
          ON CONFLICT(template_id, version) DO UPDATE SET
            contract_version = excluded.contract_version,
            slug = excluded.slug,
            language = excluded.language,
            title = excluded.title,
            description = excluded.description,
            sections_json = excluded.sections_json,
            fields_json = excluded.fields_json,
            anchors_json = excluded.anchors_json,
            layout_json = excluded.layout_json,
            source_image_ref = excluded.source_image_ref,
            source_text = excluded.source_text
          ''',
          [
            version.id,
            template.id,
            version.version,
            version.contractVersion,
            (version.slug == null || version.slug!.isEmpty)
                ? null
                : version.slug,
            version.language,
            version.title,
            (version.description == null || version.description!.isEmpty)
                ? null
                : version.description,
            jsonEncode(version.sections.map((s) => s.toJson()).toList()),
            jsonEncode(version.fields.map((f) => f.toJson()).toList()),
            jsonEncode(version.anchors.map((a) => a.toJson()).toList()),
            jsonEncode(version.layout.toJson()),
            version.sourceImageRef,
            version.sourceText,
            version.createdAt.toUtc().toIso8601String(),
          ],
        );
      }
    });
  }

  Future<Map<String, List<TemplateVersion>>> _loadVersionsByTemplateIds(
    List<String> templateIds,
  ) async {
    if (templateIds.isEmpty) return const {};
    final placeholders = List.filled(templateIds.length, '?').join(', ');
    final rows = await db
        .customSelect(
          '''
          SELECT * FROM template_versions
          WHERE template_id IN ($placeholders)
          ORDER BY template_id ASC, version ASC
          ''',
          variables: [for (final id in templateIds) Variable<String>(id)],
        )
        .get();

    final result = <String, List<TemplateVersion>>{};
    for (final row in rows) {
      final version = _hydrateVersion(row);
      result.putIfAbsent(version.templateId, () => []).add(version);
    }
    return result;
  }

  Template _hydrateTemplate(QueryRow row, List<TemplateVersion> versions) {
    final origin = TemplateOrigin.tryParse(row.read<String>('origin')) ??
        TemplateOrigin.user;
    final archivedRaw = row.readNullable<String>('archived_at');
    final deletedRaw = row.readNullable<String>('deleted_at');
    final revision = row.readNullable<int>('revision') ?? 0;

    return Template(
      id: row.read<String>('id'),
      slug: row.readNullable<String>('slug'),
      origin: origin,
      currentVersion: row.read<int>('current_version'),
      archivedAt: archivedRaw == null ? null : DateTime.parse(archivedRaw).toUtc(),
      deletedAt: deletedRaw == null ? null : DateTime.parse(deletedRaw).toUtc(),
      revision: revision,
      createdAt: DateTime.parse(row.read<String>('created_at')).toUtc(),
      updatedAt: DateTime.parse(row.read<String>('updated_at')).toUtc(),
      versions: List.unmodifiable(versions),
    );
  }

  TemplateVersion _hydrateVersion(QueryRow row) {
    final sectionsRaw =
        jsonDecode(row.read<String>('sections_json')) as List<dynamic>;
    final fieldsRaw =
        jsonDecode(row.read<String>('fields_json')) as List<dynamic>;
    final anchorsRaw = jsonDecode(
      row.readNullable<String>('anchors_json') ?? '[]',
    ) as List<dynamic>;
    final layoutRaw = jsonDecode(
      row.readNullable<String>('layout_json') ?? '{}',
    );

    return TemplateVersion(
      id: row.read<String>('id'),
      templateId: row.read<String>('template_id'),
      version: row.read<int>('version'),
      contractVersion: row.read<int>('contract_version'),
      slug: row.readNullable<String>('slug'),
      language: row.read<String>('language'),
      title: row.read<String>('title'),
      description: row.readNullable<String>('description'),
      sections: sectionsRaw
          .map(
            (e) => SectionDefinition.fromJson(
              Map<String, dynamic>.from(e as Map),
            ),
          )
          .toList(growable: false),
      fields: fieldsRaw
          .map(
            (e) => FieldDefinition.fromJson(
              Map<String, dynamic>.from(e as Map),
            ),
          )
          .toList(growable: false),
      anchors: anchorsRaw
          .map(
            (e) => TemplateAnchor.fromJson(
              Map<String, dynamic>.from(e as Map),
            ),
          )
          .toList(growable: false),
      layout: layoutRaw is Map
          ? TemplateLayout.fromJson(Map<String, dynamic>.from(layoutRaw))
          : TemplateLayout.defaults,
      sourceImageRef: row.readNullable<String>('source_image_ref'),
      sourceText: row.readNullable<String>('source_text'),
      createdAt: DateTime.parse(row.read<String>('created_at')).toUtc(),
    );
  }
}
