/// Caja normalizada (0..1) sobre la imagen o página de una plantilla.
class AnchorBBox {
  const AnchorBBox({
    required this.x,
    required this.y,
    required this.w,
    required this.h,
  });

  final double x;
  final double y;
  final double w;
  final double h;

  bool get isValid =>
      x >= 0 &&
      y >= 0 &&
      w > 0 &&
      h > 0 &&
      x + w <= 1 &&
      y + h <= 1;

  factory AnchorBBox.fromJson(Map<String, dynamic> json) {
    double read(String key) {
      final raw = json[key];
      if (raw is! num || !raw.isFinite) {
        throw FormatException('bbox.$key debe ser un número finito.');
      }
      return raw.toDouble();
    }

    return AnchorBBox(
      x: read('x'),
      y: read('y'),
      w: read('w'),
      h: read('h'),
    );
  }

  Map<String, dynamic> toJson() => {'x': x, 'y': y, 'w': w, 'h': h};

  AnchorBBox copyWith({
    double? x,
    double? y,
    double? w,
    double? h,
  }) =>
      AnchorBBox(
        x: x ?? this.x,
        y: y ?? this.y,
        w: w ?? this.w,
        h: h ?? this.h,
      );

  @override
  bool operator ==(Object other) =>
      other is AnchorBBox &&
      other.x == x &&
      other.y == y &&
      other.w == w &&
      other.h == h;

  @override
  int get hashCode => Object.hash(x, y, w, h);
}

/// Ancla espacial y semántica de una sección o campo de plantilla.
///
/// - `fieldKey` y `sectionKey` son mutuamente excluyentes.
/// - `bbox` está normalizado respecto a la imagen/página.
/// - `exampleText` alimenta el ancla semántica (vector en el DLC).
class TemplateAnchor {
  const TemplateAnchor({
    required this.id,
    this.fieldKey,
    this.sectionKey,
    required this.bbox,
    required this.page,
    this.exampleText,
    this.vectorRef,
    required this.order,
  });

  final String id;
  final String? fieldKey;
  final String? sectionKey;
  final AnchorBBox bbox;
  final int page;
  final String? exampleText;
  final String? vectorRef;
  final int order;

  bool get hasFieldTarget => fieldKey != null && fieldKey!.trim().isNotEmpty;
  bool get hasSectionTarget =>
      sectionKey != null && sectionKey!.trim().isNotEmpty;

  /// Exactamente uno de `fieldKey` o `sectionKey` debe estar presente.
  bool get hasExactlyOneTarget => hasFieldTarget != hasSectionTarget;

  factory TemplateAnchor.fromJson(Map<String, dynamic> json) {
    final id = (json['id'] as String? ?? '').trim();
    final fieldKeyRaw = (json['field_key'] as String?)?.trim();
    final sectionKeyRaw = (json['section_key'] as String?)?.trim();
    final bboxRaw = json['bbox'];
    if (bboxRaw is! Map) {
      throw const FormatException('anchors[].bbox es obligatorio.');
    }
    final pageRaw = json['page'];
    if (pageRaw is! int) {
      throw const FormatException('anchors[].page es obligatorio y entero.');
    }
    final orderRaw = json['order'];
    if (orderRaw is! int) {
      throw const FormatException('anchors[].order es obligatorio y entero.');
    }

    return TemplateAnchor(
      id: id,
      fieldKey: (fieldKeyRaw == null || fieldKeyRaw.isEmpty) ? null : fieldKeyRaw,
      sectionKey:
          (sectionKeyRaw == null || sectionKeyRaw.isEmpty) ? null : sectionKeyRaw,
      bbox: AnchorBBox.fromJson(Map<String, dynamic>.from(bboxRaw)),
      page: pageRaw,
      exampleText: (json['example_text'] as String?)?.trim(),
      vectorRef: (json['vector_ref'] as String?)?.trim(),
      order: orderRaw,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        if (fieldKey != null && fieldKey!.isNotEmpty) 'field_key': fieldKey,
        if (sectionKey != null && sectionKey!.isNotEmpty)
          'section_key': sectionKey,
        'bbox': bbox.toJson(),
        'page': page,
        if (exampleText != null && exampleText!.isNotEmpty)
          'example_text': exampleText,
        if (vectorRef != null && vectorRef!.isNotEmpty) 'vector_ref': vectorRef,
        'order': order,
      };

  TemplateAnchor copyWith({
    String? id,
    String? fieldKey,
    String? sectionKey,
    AnchorBBox? bbox,
    int? page,
    String? exampleText,
    String? vectorRef,
    int? order,
    bool clearFieldKey = false,
    bool clearSectionKey = false,
    bool clearExampleText = false,
    bool clearVectorRef = false,
  }) =>
      TemplateAnchor(
        id: id ?? this.id,
        fieldKey: clearFieldKey ? null : (fieldKey ?? this.fieldKey),
        sectionKey: clearSectionKey ? null : (sectionKey ?? this.sectionKey),
        bbox: bbox ?? this.bbox,
        page: page ?? this.page,
        exampleText:
            clearExampleText ? null : (exampleText ?? this.exampleText),
        vectorRef: clearVectorRef ? null : (vectorRef ?? this.vectorRef),
        order: order ?? this.order,
      );

  @override
  bool operator ==(Object other) =>
      other is TemplateAnchor &&
      other.id == id &&
      other.fieldKey == fieldKey &&
      other.sectionKey == sectionKey &&
      other.bbox == bbox &&
      other.page == page &&
      other.exampleText == exampleText &&
      other.vectorRef == vectorRef &&
      other.order == order;

  @override
  int get hashCode => Object.hash(
        id,
        fieldKey,
        sectionKey,
        bbox,
        page,
        exampleText,
        vectorRef,
        order,
      );
}
