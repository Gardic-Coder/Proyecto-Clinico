/// Tokens semánticos de color para campos/secciones.
///
/// La UI resuelve el token al color real según el tema claro/oscuro y las
/// reglas de accesibilidad. El contrato nunca guarda hexadecimales.
enum TemplateColorToken {
  azul('azul'),
  verde('verde'),
  violeta('violeta'),
  ambar('ambar'),
  rojo('rojo'),
  cian('cian'),
  rosa('rosa'),
  gris('gris');

  const TemplateColorToken(this.wireName);

  final String wireName;

  static TemplateColorToken? tryParse(String? raw) {
    if (raw == null) return null;
    final normalized = raw.trim().toLowerCase();
    for (final token in values) {
      if (token.wireName == normalized) return token;
    }
    return null;
  }
}

/// Tamaño de página lógico del documento.
enum TemplatePageSize {
  a4('a4'),
  letter('letter'),
  legal('legal');

  const TemplatePageSize(this.wireName);

  final String wireName;

  static TemplatePageSize? tryParse(String? raw) {
    if (raw == null) return null;
    final normalized = raw.trim().toLowerCase();
    for (final size in values) {
      if (size.wireName == normalized) return size;
    }
    return null;
  }
}

/// Orientación de la página.
enum TemplatePageOrientation {
  portrait('portrait'),
  landscape('landscape');

  const TemplatePageOrientation(this.wireName);

  final String wireName;

  static TemplatePageOrientation? tryParse(String? raw) {
    if (raw == null) return null;
    final normalized = raw.trim().toLowerCase();
    for (final orientation in values) {
      if (orientation.wireName == normalized) return orientation;
    }
    return null;
  }
}

/// Configuración física de la página del documento.
class PageLayout {
  const PageLayout({
    this.size = TemplatePageSize.a4,
    this.orientation = TemplatePageOrientation.portrait,
    this.marginsMm = 15,
  });

  final TemplatePageSize size;
  final TemplatePageOrientation orientation;
  final double marginsMm;

  factory PageLayout.fromJson(Map<String, dynamic> json) {
    final rawSize = json['size'] as String?;
    final size = rawSize == null
        ? TemplatePageSize.a4
        : TemplatePageSize.tryParse(rawSize);
    if (size == null) {
      throw FormatException('layout.page.size inválido: "$rawSize".');
    }
    final rawOrientation = json['orientation'] as String?;
    final orientation = rawOrientation == null
        ? TemplatePageOrientation.portrait
        : TemplatePageOrientation.tryParse(rawOrientation);
    if (orientation == null) {
      throw FormatException(
        'layout.page.orientation inválido: "$rawOrientation".',
      );
    }
    final rawMargins = json['margins_mm'];
    final margins = rawMargins is num && rawMargins.isFinite
        ? rawMargins.toDouble()
        : 15.0;
    return PageLayout(
      size: size,
      orientation: orientation,
      marginsMm: margins,
    );
  }

  Map<String, dynamic> toJson() => {
        'size': size.wireName,
        'orientation': orientation.wireName,
        'margins_mm': marginsMm,
      };

  PageLayout copyWith({
    TemplatePageSize? size,
    TemplatePageOrientation? orientation,
    double? marginsMm,
  }) =>
      PageLayout(
        size: size ?? this.size,
        orientation: orientation ?? this.orientation,
        marginsMm: marginsMm ?? this.marginsMm,
      );

  @override
  bool operator ==(Object other) =>
      other is PageLayout &&
      other.size == size &&
      other.orientation == orientation &&
      other.marginsMm == marginsMm;

  @override
  int get hashCode => Object.hash(size, orientation, marginsMm);
}

/// Layout de una `TemplateVersion`: página, colores por campo y orden de secciones.
class TemplateLayout {
  const TemplateLayout({
    this.page = const PageLayout(),
    this.fieldColors = const {},
    this.sectionOrder = const [],
  });

  /// Layout por defecto para plantillas v1 migradas o v2 sin layout explícito.
  static const TemplateLayout defaults = TemplateLayout();

  final PageLayout page;
  final Map<String, TemplateColorToken> fieldColors;
  final List<String> sectionOrder;

  factory TemplateLayout.fromJson(Map<String, dynamic> json) {
    final pageRaw = json['page'];
    final page = pageRaw is Map
        ? PageLayout.fromJson(Map<String, dynamic>.from(pageRaw))
        : const PageLayout();

    final colorsRaw = json['field_colors'];
    final fieldColors = <String, TemplateColorToken>{};
    if (colorsRaw is Map) {
      for (final entry in colorsRaw.entries) {
        final key = entry.key.toString().trim();
        if (key.isEmpty) {
          throw const FormatException(
            'layout.field_colors contiene una clave vacía.',
          );
        }
        final rawToken = entry.value?.toString();
        final token = TemplateColorToken.tryParse(rawToken);
        if (token == null) {
          throw FormatException(
            'layout.field_colors[$key] tiene un token inválido: "$rawToken".',
          );
        }
        fieldColors[key] = token;
      }
    }

    final orderRaw = json['section_order'];
    final sectionOrder = orderRaw is List
        ? orderRaw
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList(growable: false)
        : const <String>[];

    return TemplateLayout(
      page: page,
      fieldColors: Map.unmodifiable(fieldColors),
      sectionOrder: List.unmodifiable(sectionOrder),
    );
  }

  Map<String, dynamic> toJson() => {
        'page': page.toJson(),
        if (fieldColors.isNotEmpty)
          'field_colors': {
            for (final entry in fieldColors.entries)
              entry.key: entry.value.wireName,
          },
        if (sectionOrder.isNotEmpty) 'section_order': sectionOrder,
      };

  TemplateLayout copyWith({
    PageLayout? page,
    Map<String, TemplateColorToken>? fieldColors,
    List<String>? sectionOrder,
  }) =>
      TemplateLayout(
        page: page ?? this.page,
        fieldColors: fieldColors ?? this.fieldColors,
        sectionOrder: sectionOrder ?? this.sectionOrder,
      );

  @override
  bool operator ==(Object other) =>
      other is TemplateLayout &&
      other.page == page &&
      _mapEquals(other.fieldColors, fieldColors) &&
      _listEquals(other.sectionOrder, sectionOrder);

  @override
  int get hashCode => Object.hash(
        page,
        Object.hashAll(
          fieldColors.entries.map((e) => Object.hash(e.key, e.value)),
        ),
        Object.hashAll(sectionOrder),
      );
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _mapEquals<K, V>(Map<K, V> a, Map<K, V> b) {
  if (a.length != b.length) return false;
  for (final entry in a.entries) {
    if (!b.containsKey(entry.key) || b[entry.key] != entry.value) return false;
  }
  return true;
}
