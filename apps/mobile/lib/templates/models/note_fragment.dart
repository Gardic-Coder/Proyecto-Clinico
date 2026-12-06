import '../../geometry/normalized_bbox.dart';

/// Origen de un fragmento de nota.
enum NoteFragmentSource {
  manual('manual'),
  asr('asr'),
  ocr('ocr'),
  pdfImport('pdf_import'),
  docxImport('docx_import');

  const NoteFragmentSource(this.wireName);

  final String wireName;

  static NoteFragmentSource? tryParse(String? raw) {
    if (raw == null) return null;
    final normalized = raw.trim().toLowerCase();
    for (final value in values) {
      if (value.wireName == normalized) return value;
    }
    return null;
  }
}

/// Fragmento independiente de la libreta.
///
/// `NoteFieldValue` sigue siendo el valor canónico del documento; el fragmento
/// guarda procedencia, orden y asignación a campo.
class NoteFragment {
  const NoteFragment({
    required this.id,
    required this.noteId,
    required this.text,
    this.startOffset,
    this.endOffset,
    this.source = NoteFragmentSource.manual,
    this.confidence,
    this.fieldKey,
    this.bbox,
    this.page,
    required this.orderIndex,
    this.revision = 0,
    this.deletedAt,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String noteId;
  final String text;
  final int? startOffset;
  final int? endOffset;
  final NoteFragmentSource source;
  final double? confidence;
  final String? fieldKey;
  final NormalizedBBox? bbox;
  final int? page;
  final int orderIndex;
  final int revision;
  final DateTime? deletedAt;
  final DateTime createdAt;
  final DateTime updatedAt;

  bool get isDeleted => deletedAt != null;

  factory NoteFragment.fromJson(Map<String, dynamic> json) {
    final sourceRaw = json['source'] as String?;
    final source = sourceRaw == null
        ? NoteFragmentSource.manual
        : NoteFragmentSource.tryParse(sourceRaw);
    if (source == null) {
      throw FormatException('fragment.source inválido: "$sourceRaw".');
    }
    final bboxRaw = json['bbox'];
    final startRaw = json['start_offset'];
    final endRaw = json['end_offset'];
    final pageRaw = json['page'];
    final orderRaw = json['order_index'];
    if (orderRaw is! int || orderRaw < 0) {
      throw const FormatException(
        'fragment.order_index es obligatorio y debe ser >= 0.',
      );
    }
    final revisionRaw = json['revision'];
    final confidenceRaw = json['confidence'];

    DateTime? parseOptDate(String key) {
      final raw = json[key];
      if (raw is! String || raw.trim().isEmpty) return null;
      return DateTime.parse(raw.trim()).toUtc();
    }

    final createdAt = parseOptDate('created_at') ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final updatedAt = parseOptDate('updated_at') ?? createdAt;

    return NoteFragment(
      id: (json['id'] as String? ?? '').trim(),
      noteId: (json['note_id'] as String? ?? '').trim(),
      text: json['text'] as String? ?? '',
      startOffset: startRaw is int ? startRaw : null,
      endOffset: endRaw is int ? endRaw : null,
      source: source,
      confidence: confidenceRaw is num ? confidenceRaw.toDouble() : null,
      fieldKey: (json['field_key'] as String?)?.trim(),
      bbox: bboxRaw is Map
          ? NormalizedBBox.fromJson(Map<String, dynamic>.from(bboxRaw))
          : null,
      page: pageRaw is int ? pageRaw : null,
      orderIndex: orderRaw,
      revision: revisionRaw is int && revisionRaw >= 0 ? revisionRaw : 0,
      deletedAt: parseOptDate('deleted_at'),
      createdAt: createdAt,
      updatedAt: updatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'note_id': noteId,
        'text': text,
        if (startOffset != null) 'start_offset': startOffset,
        if (endOffset != null) 'end_offset': endOffset,
        'source': source.wireName,
        if (confidence != null) 'confidence': confidence,
        if (fieldKey != null && fieldKey!.isNotEmpty) 'field_key': fieldKey,
        if (bbox != null) 'bbox': bbox!.toJson(),
        if (page != null) 'page': page,
        'order_index': orderIndex,
        if (revision > 0) 'revision': revision,
        if (deletedAt != null)
          'deleted_at': deletedAt!.toUtc().toIso8601String(),
        'created_at': createdAt.toUtc().toIso8601String(),
        'updated_at': updatedAt.toUtc().toIso8601String(),
      };

  NoteFragment copyWith({
    String? id,
    String? noteId,
    String? text,
    int? startOffset,
    int? endOffset,
    NoteFragmentSource? source,
    double? confidence,
    String? fieldKey,
    NormalizedBBox? bbox,
    int? page,
    int? orderIndex,
    int? revision,
    DateTime? deletedAt,
    DateTime? createdAt,
    DateTime? updatedAt,
    bool clearStartOffset = false,
    bool clearEndOffset = false,
    bool clearConfidence = false,
    bool clearFieldKey = false,
    bool clearBBox = false,
    bool clearPage = false,
    bool clearDeletedAt = false,
  }) =>
      NoteFragment(
        id: id ?? this.id,
        noteId: noteId ?? this.noteId,
        text: text ?? this.text,
        startOffset:
            clearStartOffset ? null : (startOffset ?? this.startOffset),
        endOffset: clearEndOffset ? null : (endOffset ?? this.endOffset),
        source: source ?? this.source,
        confidence: clearConfidence ? null : (confidence ?? this.confidence),
        fieldKey: clearFieldKey ? null : (fieldKey ?? this.fieldKey),
        bbox: clearBBox ? null : (bbox ?? this.bbox),
        page: clearPage ? null : (page ?? this.page),
        orderIndex: orderIndex ?? this.orderIndex,
        revision: revision ?? this.revision,
        deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
        createdAt: createdAt ?? this.createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  @override
  bool operator ==(Object other) =>
      other is NoteFragment &&
      other.id == id &&
      other.noteId == noteId &&
      other.text == text &&
      other.startOffset == startOffset &&
      other.endOffset == endOffset &&
      other.source == source &&
      other.confidence == confidence &&
      other.fieldKey == fieldKey &&
      other.bbox == bbox &&
      other.page == page &&
      other.orderIndex == orderIndex &&
      other.revision == revision &&
      other.deletedAt == deletedAt &&
      other.createdAt == createdAt &&
      other.updatedAt == updatedAt;

  @override
  int get hashCode => Object.hash(
        id,
        noteId,
        text,
        startOffset,
        endOffset,
        source,
        confidence,
        fieldKey,
        bbox,
        page,
        orderIndex,
        revision,
        deletedAt,
        createdAt,
        updatedAt,
      );
}
