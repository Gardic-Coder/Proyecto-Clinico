import 'dart:convert';

import 'field_type.dart';

/// Estado de ciclo de vida de una nota clínica local (ADR 0006 §2.2).
enum NoteStatus {
  draft('draft'),
  finalized('finalized');

  const NoteStatus(this.wireName);

  final String wireName;

  static NoteStatus? tryParse(String? raw) {
    if (raw == null) return null;
    final normalized = raw.trim().toLowerCase();
    for (final s in values) {
      if (s.wireName == normalized) return s;
    }
    return null;
  }
}

/// Trazabilidad local de origen de cada campo llenado en una nota.
enum NoteValueSource {
  manual('manual'),
  asr('asr'),
  ocr('ocr'),
  pdfImport('pdf_import');

  const NoteValueSource(this.wireName);

  final String wireName;

  static NoteValueSource? tryParse(String? raw) {
    if (raw == null) return null;
    final normalized = raw.trim().toLowerCase();
    for (final s in values) {
      if (s.wireName == normalized) return s;
    }
    return null;
  }
}

/// Valor tipado de un campo dentro de una [Note].
class NoteFieldValue {
  const NoteFieldValue({
    required this.fieldKey,
    required this.fieldType,
    required this.value,
    this.source = NoteValueSource.manual,
  });

  final String fieldKey;
  final FieldType fieldType;
  final Object? value;
  final NoteValueSource source;

  factory NoteFieldValue.fromJson(Map<String, dynamic> json) {
    final fieldKey = (json['field_key'] as String? ?? '').trim();
    final rawType = json['field_type'] as String?;
    final fieldType = FieldType.tryParse(rawType);
    if (fieldType == null) {
      throw FormatException(
        'values[$fieldKey].field_type inválido: "$rawType".',
      );
    }

    final rawSource = json['source'] as String?;
    final source = rawSource == null
        ? NoteValueSource.manual
        : NoteValueSource.tryParse(rawSource);
    if (source == null) {
      throw FormatException(
        'values[$fieldKey].source inválido: "$rawSource".',
      );
    }

    final rawVal = json['value'];
    final Object? normalizedValue;
    if (rawVal is List) {
      normalizedValue =
          rawVal.map((e) => e.toString()).toList(growable: false);
    } else {
      normalizedValue = rawVal;
    }

    return NoteFieldValue(
      fieldKey: fieldKey,
      fieldType: fieldType,
      value: normalizedValue,
      source: source,
    );
  }

  Map<String, dynamic> toJson() => {
        'field_key': fieldKey,
        'field_type': fieldType.wireName,
        'value': value,
        'source': source.wireName,
      };
}

/// Instancia clínica local-first fijada a una `(templateId, templateVersion)`.
class Note {
  const Note({
    required this.id,
    required this.templateId,
    required this.templateVersion,
    required this.title,
    required this.status,
    required this.values,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
    this.contractVersion = kTemplateContractVersion,
  });

  final int contractVersion;
  final String id;
  final String templateId;
  final int templateVersion;
  final String title;
  final NoteStatus status;
  final List<NoteFieldValue> values;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? deletedAt;

  NoteFieldValue? valueByKey(String fieldKey) {
    for (final item in values) {
      if (item.fieldKey == fieldKey) return item;
    }
    return null;
  }

  factory Note.fromJsonString(String rawJson) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Note debe ser un objeto JSON raíz.');
    }
    return Note.fromJson(decoded);
  }

  factory Note.fromJson(Map<String, dynamic> json) {
    final contractVersion =
        json['contract_version'] as int? ?? kTemplateContractVersion;
    final templateVersionRaw = json['template_version'];
    if (templateVersionRaw is! int) {
      throw const FormatException(
        'template_version es obligatorio y debe ser entero.',
      );
    }
    final rawStatus = json['status'] as String?;
    final status = NoteStatus.tryParse(rawStatus);
    if (status == null) {
      throw FormatException('status inválido: "$rawStatus".');
    }

    final valuesRaw = json['values'];
    final values = valuesRaw is List
        ? valuesRaw
            .map(
              (e) => NoteFieldValue.fromJson(
                Map<String, dynamic>.from(e as Map),
              ),
            )
            .toList(growable: false)
        : const <NoteFieldValue>[];

    DateTime? parseOptDate(String key) {
      final raw = json[key] as String?;
      if (raw == null || raw.trim().isEmpty) return null;
      return DateTime.parse(raw.trim()).toUtc();
    }

    final createdAt = parseOptDate('created_at') ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final updatedAt = parseOptDate('updated_at') ?? createdAt;

    return Note(
      contractVersion: contractVersion,
      id: (json['id'] as String? ?? '').trim(),
      templateId: (json['template_id'] as String? ?? '').trim(),
      templateVersion: templateVersionRaw,
      title: (json['title'] as String? ?? '').trim(),
      status: status,
      values: values,
      createdAt: createdAt,
      updatedAt: updatedAt,
      deletedAt: parseOptDate('deleted_at'),
    );
  }

  Map<String, dynamic> toJson() => {
        'contract_version': contractVersion,
        'id': id,
        'template_id': templateId,
        'template_version': templateVersion,
        'title': title,
        'status': status.wireName,
        'created_at': createdAt.toUtc().toIso8601String(),
        'updated_at': updatedAt.toUtc().toIso8601String(),
        if (deletedAt != null)
          'deleted_at': deletedAt!.toUtc().toIso8601String(),
        'values': values.map((v) => v.toJson()).toList(),
      };

  String toJsonString({bool pretty = true}) => pretty
      ? const JsonEncoder.withIndent('  ').convert(toJson())
      : jsonEncode(toJson());
}

/// Estado de un campo extraído automáticamente (alineado con `mednexo-ml` #60/#67).
enum ExtractionStatus {
  exact('exact'),
  uncertain('uncertain'),
  missing('missing'),
  empty('empty');

  const ExtractionStatus(this.wireName);

  final String wireName;

  static ExtractionStatus? tryParse(String? raw) {
    if (raw == null) return null;
    final normalized = raw.trim().toLowerCase();
    for (final s in values) {
      if (s.wireName == normalized) return s;
    }
    return null;
  }
}

/// Span auditable sobre el texto origen (`text.substring(start, end)`).
class ExtractionSpan {
  const ExtractionSpan({
    required this.start,
    required this.end,
    this.text,
  });

  final int start;
  final int end;
  final String? text;

  factory ExtractionSpan.fromJson(Map<String, dynamic> json) {
    final start = json['start'];
    final end = json['end'];
    if (start is! int || end is! int || start < 0 || end < start) {
      throw FormatException('Span inválido: start=$start, end=$end.');
    }
    return ExtractionSpan(
      start: start,
      end: end,
      text: json['text'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
        'start': start,
        'end': end,
        if (text != null) 'text': text,
      };

  @override
  bool operator ==(Object other) =>
      other is ExtractionSpan &&
      other.start == start &&
      other.end == end &&
      other.text == text;

  @override
  int get hashCode => Object.hash(start, end, text);
}

/// Contrato de salida por campo para extracción heurística (#29) y ML (#60).
class FieldExtractionResult {
  const FieldExtractionResult({
    required this.fieldKey,
    required this.value,
    required this.confidence,
    required this.status,
    this.needsReview = false,
    this.sourceSpans = const [],
  });

  final String fieldKey;
  final Object? value;
  final double confidence;
  final ExtractionStatus status;
  final bool needsReview;
  final List<ExtractionSpan> sourceSpans;

  factory FieldExtractionResult.fromJson(Map<String, dynamic> json) {
    final fieldKey = (json['field_key'] as String? ?? '').trim();
    final confRaw = json['confidence'];
    if (confRaw is! num || !confRaw.isFinite || confRaw < 0 || confRaw > 1) {
      throw FormatException(
        'fields[$fieldKey].confidence debe estar entre 0 y 1.',
      );
    }
    final statusRaw = json['status'] as String?;
    final status = ExtractionStatus.tryParse(statusRaw);
    if (status == null) {
      throw FormatException(
        'fields[$fieldKey].status inválido: "$statusRaw".',
      );
    }
    final spansRaw = json['source_spans'];
    final spans = spansRaw is List
        ? spansRaw
            .map(
              (e) => ExtractionSpan.fromJson(
                Map<String, dynamic>.from(e as Map),
              ),
            )
            .toList(growable: false)
        : const <ExtractionSpan>[];
    final rawVal = json['value'];
    final normalizedVal = rawVal is List
        ? rawVal.map((e) => e.toString()).toList(growable: false)
        : rawVal;

    return FieldExtractionResult(
      fieldKey: fieldKey,
      value: normalizedVal,
      confidence: confRaw.toDouble(),
      status: status,
      needsReview: json['needs_review'] as bool? ?? false,
      sourceSpans: spans,
    );
  }

  Map<String, dynamic> toJson() => {
        'field_key': fieldKey,
        'value': value,
        'confidence': confidence,
        'status': status.wireName,
        'needs_review': needsReview,
        if (sourceSpans.isNotEmpty)
          'source_spans': sourceSpans.map((s) => s.toJson()).toList(),
      };
}

/// Paquete completo de extracción schema-aware (`ml-extraction.v1.schema.json`).
class TemplateExtractionPayload {
  const TemplateExtractionPayload({
    this.contractVersion = kTemplateContractVersion,
    required this.templateId,
    required this.templateVersion,
    this.engine,
    required this.fields,
  });

  final int contractVersion;
  final String templateId;
  final int templateVersion;
  final String? engine;
  final List<FieldExtractionResult> fields;

  factory TemplateExtractionPayload.fromJson(Map<String, dynamic> json) {
    final contractVersion =
        json['contract_version'] as int? ?? kTemplateContractVersion;
    final templateVersion = json['template_version'];
    if (templateVersion is! int || templateVersion < 1) {
      throw const FormatException('template_version inválido.');
    }
    final fieldsRaw = json['fields'];
    final fields = fieldsRaw is List
        ? fieldsRaw
            .map(
              (e) => FieldExtractionResult.fromJson(
                Map<String, dynamic>.from(e as Map),
              ),
            )
            .toList(growable: false)
        : const <FieldExtractionResult>[];

    return TemplateExtractionPayload(
      contractVersion: contractVersion,
      templateId: (json['template_id'] as String? ?? '').trim(),
      templateVersion: templateVersion,
      engine: (json['engine'] as String?)?.trim(),
      fields: fields,
    );
  }

  Map<String, dynamic> toJson() => {
        'contract_version': contractVersion,
        'template_id': templateId,
        'template_version': templateVersion,
        if (engine != null && engine!.isNotEmpty) 'engine': engine,
        'fields': fields.map((f) => f.toJson()).toList(),
      };
}
