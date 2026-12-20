import '../models/template_models.dart';
import '../validation/template_validator.dart';
import '../versioning/template_versioning.dart';
import 'asset_template_source.dart';
import 'template_store.dart';

/// Error operativo del registro de plantillas (colisiones, protección semilla).
class TemplateRegistryException implements Exception {
  const TemplateRegistryException({
    required this.code,
    required this.message,
  });

  final String code;
  final String message;

  @override
  String toString() => 'TemplateRegistryException($code: $message)';
}

/// Registro declarativo unificado de plantillas semilla (`seed`) y de usuario (`user`).
///
/// Ofrece auto-descubrimiento desde assets JSON, persistencia desacoplada vía
/// [TemplateStore], edición Copy-on-Write, duplicado a plantilla de usuario,
/// archivo suave (`archived_at`), import/export JSON y búsqueda sin tildes.
class TemplateRegistry {
  TemplateRegistry({
    this.officialSource,
    TemplateStore? userStore,
    TemplateValidator? validator,
    TemplateVersioningService? versioning,
  })  : _userStore = userStore ?? MemoryTemplateStore(),
        _validator = validator ?? const TemplateValidator(),
        _versioning = versioning ?? const TemplateVersioningService();

  final OfficialTemplateSource? officialSource;
  final TemplateStore _userStore;
  final TemplateValidator _validator;
  final TemplateVersioningService _versioning;

  final Map<String, Template> _seeds = {};
  final Map<String, Template> _user = {};

  /// Carga y valida todas las plantillas semilla y personalizadas.
  Future<void> loadAll() async {
    if (officialSource != null) {
      final loadedSeeds = await officialSource!.loadSeedTemplates();
      final nextSeeds = <String, Template>{};
      final seedSlugs = <String>{};
      for (final tpl in loadedSeeds) {
        final seed = tpl.copyWith(origin: TemplateOrigin.seed).migratedToV2();
        _validator.validateTemplateOrThrow(seed);
        if (nextSeeds.containsKey(seed.id)) {
          throw TemplateRegistryException(
            code: 'duplicate_seed_id',
            message: 'ID de plantilla semilla duplicado: "${seed.id}".',
          );
        }
        if (seed.slug != null && !seedSlugs.add(seed.slug!)) {
          throw TemplateRegistryException(
            code: 'duplicate_seed_slug',
            message: 'Slug de plantilla semilla duplicado: "${seed.slug}".',
          );
        }
        nextSeeds[seed.id] = seed;
      }
      _seeds
        ..clear()
        ..addAll(nextSeeds);
    }

    final loadedUser = await _userStore.loadUserTemplates();
    final nextUser = <String, Template>{};
    for (final tpl in loadedUser) {
      final userTpl = tpl.copyWith(origin: TemplateOrigin.user).migratedToV2();
      _validator.validateTemplateOrThrow(userTpl);
      if (_seeds.containsKey(userTpl.id)) {
        throw TemplateRegistryException(
          code: 'seed_id_collision',
          message:
              'La plantilla de usuario "${userTpl.id}" colisiona con una plantilla semilla.',
        );
      }
      nextUser[userTpl.id] = userTpl;
    }
    _user
      ..clear()
      ..addAll(nextUser);
  }

  /// Registra una plantilla semilla en memoria tras validarla.
  void registerSeed(Template template) {
    final seed = template.copyWith(origin: TemplateOrigin.seed).migratedToV2();
    _validator.validateTemplateOrThrow(seed);
    if (_user.containsKey(seed.id)) {
      throw TemplateRegistryException(
        code: 'id_collision',
        message: 'Ya existe una plantilla de usuario con ID "${seed.id}".',
      );
    }
    _seeds[seed.id] = seed;
  }

  /// Valida, persiste y registra una plantilla personalizada de usuario.
  Future<Template> registerUserTemplate(
    Template template, {
    bool allowOverwriteUser = true,
  }) async {
    final existingUser = _user[template.id];
    final baseRevision = existingUser != null &&
            existingUser.revision > template.revision
        ? existingUser.revision
        : template.revision;
    final userTpl = template
        .copyWith(
          origin: TemplateOrigin.user,
          revision: baseRevision + 1,
        )
        .migratedToV2();
    _validator.validateTemplateOrThrow(userTpl);

    if (_seeds.containsKey(userTpl.id)) {
      throw TemplateRegistryException(
        code: 'seed_id_protected',
        message:
            'El ID "${userTpl.id}" pertenece a una plantilla semilla. Duplícala con otro ID para personalizarla.',
      );
    }
    if (!allowOverwriteUser && _user.containsKey(userTpl.id)) {
      throw TemplateRegistryException(
        code: 'duplicate_user_id',
        message: 'Ya existe una plantilla personalizada con ID "${userTpl.id}".',
      );
    }

    await _userStore.saveUserTemplate(userTpl);
    _user[userTpl.id] = userTpl;
    return userTpl;
  }

  /// Edita una plantilla de usuario aplicando Copy-on-Write si ya tiene notas.
  Future<TemplateEditOutcome> applyEdit({
    required String templateId,
    required TemplateVersion editedDraft,
    required bool hasAssociatedNotes,
    required String newVersionId,
    DateTime? now,
  }) async {
    if (_seeds.containsKey(templateId)) {
      throw TemplateRegistryException(
        code: 'seed_immutable',
        message:
            'Las plantillas semilla no se editan directamente; usa duplicateAsUserTemplate().',
      );
    }
    final existing = _user[templateId];
    if (existing == null) {
      throw TemplateRegistryException(
        code: 'not_found',
        message: 'No existe ninguna plantilla de usuario con ID "$templateId".',
      );
    }

    final outcome = _versioning.applyEdit(
      template: existing,
      editedDraft: editedDraft.migratedToV2(),
      hasAssociatedNotes: hasAssociatedNotes,
      newVersionId: newVersionId,
      now: now,
    );
    await _userStore.saveUserTemplate(outcome.template);
    _user[templateId] = outcome.template;
    return outcome;
  }

  /// Duplica cualquier plantilla (semilla o de usuario) como nueva plantilla
  /// editable del usuario iniciando en `version = 1`.
  Future<Template> duplicateAsUserTemplate({
    required String sourceTemplateId,
    required String newTemplateId,
    required String newVersionId,
    String? newTitle,
    DateTime? now,
  }) async {
    final source = byId(sourceTemplateId);
    final sourceActive = source?.activeVersion;
    if (source == null || sourceActive == null) {
      throw TemplateRegistryException(
        code: 'not_found',
        message: 'Plantilla origen "$sourceTemplateId" no encontrada.',
      );
    }

    final ts = (now ?? DateTime.now()).toUtc();
    final clonedVersion = sourceActive.copyWith(
      id: newVersionId,
      templateId: newTemplateId,
      slug: '',
      version: 1,
      title: (newTitle != null && newTitle.trim().isNotEmpty)
          ? newTitle.trim()
          : '${sourceActive.title} (copia)',
      createdAt: ts,
    );
    final cloned = Template(
      id: newTemplateId,
      slug: null,
      origin: TemplateOrigin.user,
      currentVersion: 1,
      createdAt: ts,
      updatedAt: ts,
      versions: [
        TemplateVersion(
          id: clonedVersion.id,
          templateId: clonedVersion.templateId,
          version: 1,
          contractVersion: clonedVersion.contractVersion,
          language: clonedVersion.language,
          title: clonedVersion.title,
          description: clonedVersion.description,
          sections: clonedVersion.sections,
          fields: clonedVersion.fields,
          anchors: clonedVersion.anchors,
          layout: clonedVersion.layout,
          sourceImageRef: clonedVersion.sourceImageRef,
          sourceText: clonedVersion.sourceText,
          createdAt: ts,
        ),
      ],
    );
    return registerUserTemplate(cloned, allowOverwriteUser: false);
  }

  /// Archiva (soft-archive) una plantilla de usuario sin romper notas previas.
  Future<Template> archiveUserTemplate(String id, {DateTime? now}) async {
    if (_seeds.containsKey(id)) {
      throw TemplateRegistryException(
        code: 'seed_protected',
        message: 'No se puede archivar ni borrar la plantilla semilla "$id".',
      );
    }
    final existing = _user[id];
    if (existing == null) {
      throw TemplateRegistryException(
        code: 'not_found',
        message: 'No existe plantilla de usuario con ID "$id".',
      );
    }
    final ts = (now ?? DateTime.now()).toUtc();
    final archived = existing.copyWith(
      archivedAt: ts,
      updatedAt: ts,
      revision: existing.revision + 1,
    );
    await _userStore.saveUserTemplate(archived);
    _user[id] = archived;
    return archived;
  }

  /// Importa una plantilla de usuario desde JSON.
  Future<Template> importUserTemplateFromJson(
    String rawJson, {
    bool allowOverwriteUser = true,
  }) async {
    final parsed = Template.fromJsonString(rawJson);
    return registerUserTemplate(
      parsed,
      allowOverwriteUser: allowOverwriteUser,
    );
  }

  /// Exporta cualquier plantilla registrada (semilla o de usuario) a JSON.
  String exportToJson(String id, {bool pretty = true}) {
    final tpl = byId(id);
    if (tpl == null) {
      throw TemplateRegistryException(
        code: 'not_found',
        message: 'No existe plantilla registrada con ID "$id".',
      );
    }
    return tpl.toJsonString(pretty: pretty);
  }

  /// Elimina una plantilla de usuario (protege plantillas semilla).
  Future<bool> removeUserTemplate(String id) async {
    if (_seeds.containsKey(id)) {
      throw TemplateRegistryException(
        code: 'seed_protected',
        message: 'No se puede eliminar la plantilla semilla "$id".',
      );
    }
    final removed = await _userStore.deleteUserTemplate(id);
    _user.remove(id);
    return removed;
  }

  /// Lista de plantillas ordenadas por título activo.
  List<Template> all({bool includeArchived = false}) {
    final list = <Template>[
      ..._seeds.values,
      ..._user.values,
    ].where((t) => includeArchived || !t.isArchived).toList()
      ..sort(
        (a, b) => _normalize(a.activeVersion?.title ?? a.id)
            .compareTo(_normalize(b.activeVersion?.title ?? b.id)),
      );
    return List.unmodifiable(list);
  }

  List<Template> get seeds {
    final list = _seeds.values.toList()
      ..sort(
        (a, b) => _normalize(a.activeVersion?.title ?? a.id)
            .compareTo(_normalize(b.activeVersion?.title ?? b.id)),
      );
    return List.unmodifiable(list);
  }

  List<Template> userTemplates({bool includeArchived = false}) {
    final list = _user.values
        .where((t) => includeArchived || !t.isArchived)
        .toList()
      ..sort(
        (a, b) => _normalize(a.activeVersion?.title ?? a.id)
            .compareTo(_normalize(b.activeVersion?.title ?? b.id)),
      );
    return List.unmodifiable(list);
  }

  Template? byId(String id) => _seeds[id] ?? _user[id];

  Template? bySlug(String slug) {
    final target = slug.trim().toLowerCase();
    for (final t in _seeds.values) {
      if (t.slug?.toLowerCase() == target) return t;
    }
    for (final t in _user.values) {
      if (t.slug?.toLowerCase() == target) return t;
    }
    return null;
  }

  /// Búsqueda textual insensible a tildes sobre título, slug, descripción y
  /// etiquetas de campos de la versión activa.
  List<Template> search(String query, {bool includeArchived = false}) {
    final normalized = _normalize(query);
    final candidates = all(includeArchived: includeArchived);
    if (normalized.isEmpty) return candidates;
    final terms = normalized.split(RegExp(r'\s+')).where((t) => t.isNotEmpty);

    return candidates.where((tpl) {
      final active = tpl.activeVersion;
      final fieldLabels =
          active?.fields.map((f) => f.label).join(' ') ?? '';
      final haystack = _normalize(
        '${active?.title ?? ''} ${tpl.slug ?? ''} ${active?.description ?? ''} $fieldLabels',
      );
      return terms.every(haystack.contains);
    }).toList(growable: false);
  }

  static String _normalize(String input) {
    const replacements = {
      'á': 'a',
      'é': 'e',
      'í': 'i',
      'ó': 'o',
      'ú': 'u',
      'ü': 'u',
      'ñ': 'n',
    };
    var lower = input.trim().toLowerCase();
    replacements.forEach((k, v) {
      lower = lower.replaceAll(k, v);
    });
    return lower;
  }
}
