import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../templates/models/field_type.dart';

/// Sección ordenada lista para renderizar o exportar en PDF según el estilo de la plantilla.
class DocumentSectionEntry {
  const DocumentSectionEntry({
    required this.label,
    required this.body,
    this.sectionTitle,
    this.style = SectionStyle.narrative,
  });

  final String label;
  final String body;
  final String? sectionTitle;
  final SectionStyle style;
}

/// Exportador nativo de notas clínicas a PDF A4 multipágina (sin red).
class PdfExporter {
  const PdfExporter._();

  static const MethodChannel _channel = MethodChannel('mednexo/pdf_exporter');

  static bool get isSupported => !kIsWeb && Platform.isAndroid;

  static Future<String?> exportAndShare({
    required String title,
    required String subtitle,
    required List<DocumentSectionEntry> sections,
    required String fileName,
  }) async {
    if (!isSupported) {
      throw UnsupportedError(
        'La exportación directa a PDF está disponible en la app Android.',
      );
    }
    return _channel.invokeMethod<String>('exportAndSharePdf', {
      'title': title,
      'subtitle': subtitle,
      'fileName': fileName,
      'sections': [
        for (final s in sections)
          {
            'label': s.label,
            'body': s.body,
            if (s.sectionTitle != null) 'sectionTitle': s.sectionTitle,
            'style': s.style.wireName,
          },
      ],
    });
  }
}
