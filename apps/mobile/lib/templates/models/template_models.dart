import 'dart:convert';

import 'field_definition.dart';
import 'field_type.dart';
import 'section_definition.dart';

/// Origen lógico de una plantilla dentro de MedNexo (ADR 0006 §2.2).
enum TemplateOrigin {
  seed('seed'),
  user('user');

  const TemplateOrigin(this.wireName);

  final String wireName;

  static TemplateOrigin? tryParse(String? raw) {
    if (raw == null) return null;
    final normalized = raw.trim().toLowerCase();
    for (final v in values) {
      if (v.wireName == normalized) return v;
    }
    return null;
  }
}

/// Snapshot inmutable de la estructura de una plantilla (secciones + campos).
///
/// Una vez que al menos una [Note] referencia esta `(templateId, version)`,
/// toda edición estructural crea una nueva versión `version + 1` (Copy-on-Write).
class TemplateVersion {
  const TemplateVersion({
    required this.id,
    required this.templateId,
    required this.version,
    this.contractVersion = kTemplateContractVersion,
    this.slug,
    this.language = 'es',
    required this.title,
    this.description,
    this.sections = const [],
    required this.fields,
    required this.createdAt,
  });

  final String id;
  final String templateId;
  final int version;
  final int contractVersion;
  final String? slug;
  final String language;
  final String title;
  final String? description;
  final List<SectionDefinition> sections;
  final List<FieldDefinition> fields;
  final DateTime createdAt;

  /// Secciones ordenadas por `order` ascendente.
  List<SectionDefinition> get orderedSections {
    final copy = sections.toList()..sort((a, b) => a.order.compareTo(b.order));
    return List.unmodifiable(copy);
  }

  /// Campos ordenados por `order` ascendente.
  List<FieldDefinition> get orderedFields {
    final copy = fields.toList()..sort((a, b) => a.order.compareTo(b.order));
    return List.unmodifiable(copy);
  }

  /// Campos pertenecientes a una sección dada (o sin sección si `sectionKey == null`).
  List<FieldDefinition> fieldsForSection(String? sectionKey) => orderedFields
      .where((f) => f.sectionKey == sectionKey)
      .toList(growable: false);

  /// Busca una definición de campo por su clave estable.
  FieldDefinition? fieldByKey(String key) {
    for (final field in fields) {
      if (field.key == key) return field;
    }
    return null;
  }

  factory TemplateVersion.fromJsonString(String rawJson) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException(
        'TemplateVersion debe ser un objeto JSON raíz.',
      );
    }
    return TemplateVersion.fromJson(decoded);
  }

  factory TemplateVersion.fromJson(Map<String, dynamic> json) {
    final contractVersionRaw = json['contract_version'];
    if (contractVersionRaw is! int) {
      throw const FormatException(
        'contract_version es obligatorio y debe ser entero.',
      );
    }
    final versionRaw = json['version'];
    if (versionRaw is! int) {
      throw const FormatException('version es obligatorio y debe ser entero.');
    }

    final sectionsRaw = json['sections'];
    final sections = sectionsRaw is List
        ? sectionsRaw
            .map(
              (e) => SectionDefinition.fromJson(
                Map<String, dynamic>.from(e as Map),
              ),
            )
            .toList(growable: false)
        : const <SectionDefinition>[];

    final fieldsRaw = json['fields'];
    final fields = fieldsRaw is List
        ? fieldsRaw
            .map(
              (e) => FieldDefinition.fromJson(
                Map<String, dynamic>.from(e as Map),
              ),
            )
            .toList(growable: false)
        : const <FieldDefinition>[];

    final createdRaw = json['created_at'] as String?;
    final createdAt = createdRaw != null && createdRaw.trim().isNotEmpty
        ? DateTime.parse(createdRaw.trim()).toUtc()
        : DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

    return TemplateVersion(
      id: (json['id'] as String? ?? '').trim(),
      templateId: (json['template_id'] as String? ?? '').trim(),
      version: versionRaw,
      contractVersion: contractVersionRaw,
      slug: (json['slug'] as String?)?.trim(),
      language: (json['language'] as String? ?? 'es').trim(),
      title: (json['title'] as String? ?? '').trim(),
      description: (json['description'] as String?)?.trim(),
      sections: sections,
      fields: fields,
      createdAt: createdAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'template_id': templateId,
        'version': version,
        'contract_version': contractVersion,
        if (slug != null && slug!.isNotEmpty) 'slug': slug,
        if (language != 'es') 'language': language,
        'title': title,
        if (description != null && description!.isNotEmpty)
          'description': description,
        'created_at': createdAt.toUtc().toIso8601String(),
        if (sections.isNotEmpty)
          'sections': sections.map((s) => s.toJson()).toList(),
        'fields': fields.map((f) => f.toJson()).toList(),
      };

  String toJsonString({bool pretty = true}) => pretty
      ? const JsonEncoder.withIndent('  ').convert(toJson())
      : jsonEncode(toJson());

  TemplateVersion copyWith({
    String? id,
    String? templateId,
    int? version,
    int? contractVersion,
    String? slug,
    String? language,
    String? title,
    String? description,
    List<SectionDefinition>? sections,
    List<FieldDefinition>? fields,
    DateTime? createdAt,
  }) =>
      TemplateVersion(
        id: id ?? this.id,
        templateId: templateId ?? this.templateId,
        version: version ?? this.version,
        contractVersion: contractVersion ?? this.contractVersion,
        slug: slug ?? this.slug,
        language: language ?? this.language,
        title: title ?? this.title,
        description: description ?? this.description,
        sections: sections ?? this.sections,
        fields: fields ?? this.fields,
        createdAt: createdAt ?? this.createdAt,
      );
}

/// Identidad lógica de una plantilla con su historial inmutable de versiones.
class Template {
  const Template({
    required this.id,
    this.slug,
    required this.origin,
    required this.currentVersion,
    this.archivedAt,
    required this.createdAt,
    required this.updatedAt,
    required this.versions,
  });

  final String id;

  /// Identificador estable para plantillas semilla (ej. `soap`, `evolucion`).
  final String? slug;
  final TemplateOrigin origin;
  final int currentVersion;
  final DateTime? archivedAt;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<TemplateVersion> versions;

  bool get isArchived => archivedAt != null;

  /// Versión activa indicada por [currentVersion].
  TemplateVersion? get activeVersion => versionByNumber(currentVersion);

  /// Busca una versión histórica exacta por número.
  TemplateVersion? versionByNumber(int version) {
    for (final v in versions) {
      if (v.version == version) return v;
    }
    return null;
  }

  factory Template.fromJsonString(String rawJson) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Template debe ser un objeto JSON raíz.');
    }
    return Template.fromJson(decoded);
  }

  factory Template.fromJson(Map<String, dynamic> json) {
    final rawOrigin = json['origin'] as String?;
    final origin = TemplateOrigin.tryParse(rawOrigin);
    if (origin == null) {
      throw FormatException('origin inválido: "$rawOrigin".');
    }

    final currentVersionRaw = json['current_version'];
    if (currentVersionRaw is! int) {
      throw const FormatException(
        'current_version es obligatorio y debe ser entero.',
      );
    }

    final versionsRaw = json['versions'];
    final versions = versionsRaw is List
        ? versionsRaw
            .map(
              (e) => TemplateVersion.fromJson(
                Map<String, dynamic>.from(e as Map),
              ),
            )
            .toList(growable: false)
        : const <TemplateVersion>[];

    DateTime? parseOptDate(String key) {
      final raw = json[key] as String?;
      if (raw == null || raw.trim().isEmpty) return null;
      return DateTime.parse(raw.trim()).toUtc();
    }

    final createdAt = parseOptDate('created_at') ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final updatedAt = parseOptDate('updated_at') ?? createdAt;

    return Template(
      id: (json['id'] as String? ?? '').trim(),
      slug: (json['slug'] as String?)?.trim(),
      origin: origin,
      currentVersion: currentVersionRaw,
      archivedAt: parseOptDate('archived_at'),
      createdAt: createdAt,
      updatedAt: updatedAt,
      versions: versions,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        if (slug != null && slug!.isNotEmpty) 'slug': slug,
        'origin': origin.wireName,
        'current_version': currentVersion,
        if (archivedAt != null)
          'archived_at': archivedAt!.toUtc().toIso8601String(),
        'created_at': createdAt.toUtc().toIso8601String(),
        'updated_at': updatedAt.toUtc().toIso8601String(),
        'versions': versions.map((v) => v.toJson()).toList(),
      };

  String toJsonString({bool pretty = true}) => pretty
      ? const JsonEncoder.withIndent('  ').convert(toJson())
      : jsonEncode(toJson());

  Template copyWith({
    String? id,
    String? slug,
    TemplateOrigin? origin,
    int? currentVersion,
    DateTime? archivedAt,
    bool clearArchivedAt = false,
    DateTime? createdAt,
    DateTime? updatedAt,
    List<TemplateVersion>? versions,
  }) =>
      Template(
        id: id ?? this.id,
        slug: slug ?? this.slug,
        origin: origin ?? this.origin,
        currentVersion: currentVersion ?? this.currentVersion,
        archivedAt: clearArchivedAt ? null : (archivedAt ?? this.archivedAt),
        createdAt: createdAt ?? this.createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        versions: versions ?? this.versions,
      );
}
