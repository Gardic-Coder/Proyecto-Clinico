import '../../../geometry/normalized_bbox.dart';

/// Esquinas de redimensionado de una caja normalizada.
enum BoxResizeCorner { topLeft, topRight, bottomLeft, bottomRight }

/// Caja editable del editor visual de recuadros (#202).
///
/// Las coordenadas viven siempre normalizadas 0..1 para que el guardado sea
/// independiente de la resolución, el zoom y la plataforma.
class EditableBox {
  const EditableBox({
    required this.id,
    required this.text,
    required this.bbox,
    this.page = 0,
    this.label = '',
    this.fieldKey,
    this.sectionKey,
    this.confidence,
  });

  final String id;
  final String text;
  final NormalizedBBox bbox;
  final int page;
  final String label;
  final String? fieldKey;
  final String? sectionKey;
  final double? confidence;

  bool get hasTarget =>
      (fieldKey != null && fieldKey!.isNotEmpty) ||
      (sectionKey != null && sectionKey!.isNotEmpty);

  String get displayLabel {
    if (label.trim().isNotEmpty) return label.trim();
    if (fieldKey != null && fieldKey!.isNotEmpty) return fieldKey!;
    if (sectionKey != null && sectionKey!.isNotEmpty) return sectionKey!;
    return text.trim().isEmpty ? 'Caja' : text.trim();
  }

  EditableBox copyWith({
    String? text,
    NormalizedBBox? bbox,
    int? page,
    String? label,
    String? fieldKey,
    String? sectionKey,
    double? confidence,
    bool clearFieldKey = false,
    bool clearSectionKey = false,
  }) =>
      EditableBox(
        id: id,
        text: text ?? this.text,
        bbox: bbox ?? this.bbox,
        page: page ?? this.page,
        label: label ?? this.label,
        fieldKey: clearFieldKey ? null : (fieldKey ?? this.fieldKey),
        sectionKey: clearSectionKey ? null : (sectionKey ?? this.sectionKey),
        confidence: confidence ?? this.confidence,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'text': text,
        'bbox': bbox.toJson(),
        'page': page,
        'label': label,
        if (fieldKey != null) 'field_key': fieldKey,
        if (sectionKey != null) 'section_key': sectionKey,
        if (confidence != null) 'confidence': confidence,
      };

  factory EditableBox.fromJson(Map<String, dynamic> json) {
    final bboxRaw = json['bbox'];
    if (bboxRaw is! Map) {
      throw const FormatException('La caja no tiene bbox.');
    }
    final bbox = NormalizedBBox.fromJson(Map<String, dynamic>.from(bboxRaw));
    if (!bbox.isValid) {
      throw const FormatException('La caja tiene un bbox fuera de 0..1.');
    }
    final id = (json['id'] as String? ?? '').trim();
    if (id.isEmpty) {
      throw const FormatException('La caja no tiene id.');
    }
    final confidenceRaw = json['confidence'];
    return EditableBox(
      id: id,
      text: json['text'] as String? ?? '',
      bbox: bbox,
      page: json['page'] as int? ?? 0,
      label: json['label'] as String? ?? '',
      fieldKey: json['field_key'] as String?,
      sectionKey: json['section_key'] as String?,
      confidence:
          confidenceRaw is num ? confidenceRaw.toDouble() : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is EditableBox &&
      other.id == id &&
      other.text == text &&
      other.bbox == bbox &&
      other.page == page &&
      other.label == label &&
      other.fieldKey == fieldKey &&
      other.sectionKey == sectionKey &&
      other.confidence == confidence;

  @override
  int get hashCode => Object.hash(
        id,
        text,
        bbox,
        page,
        label,
        fieldKey,
        sectionKey,
        confidence,
      );
}
