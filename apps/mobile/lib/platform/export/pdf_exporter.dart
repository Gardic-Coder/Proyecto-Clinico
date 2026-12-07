import 'client_pdf_builder.dart';
import 'document_section_entry.dart';
import 'export_transport.dart';

export 'document_section_entry.dart';

/// Exportador de notas clínicas a PDF A4 multipágina (sin red).
///
/// - En Android usa `PdfDocument` nativo y la hoja de compartir (`FileProvider`).
/// - En Web/PWA genera el PDF en cliente (`ClientPdfBuilder`) y lo descarga en
///   memoria sin persistir PHI en caché web ni service worker.
class PdfExporter {
  const PdfExporter._();

  static const String mimeType = 'application/pdf';

  static bool get isSupported => isAndroidNative || isWebExport;

  static Future<String?> exportAndShare({
    required String title,
    required String subtitle,
    required List<DocumentSectionEntry> sections,
    required String fileName,
  }) async {
    if (!isSupported) {
      throw UnsupportedError(
        'La exportación directa a PDF está disponible en Android y en la PWA.',
      );
    }
    if (isWebExport) {
      final bytes = ClientPdfBuilder.buildPdfBytes(
        title: title,
        subtitle: subtitle,
        sections: sections,
      );
      final normalized = fileName.trim().toLowerCase().endsWith('.pdf')
          ? fileName.trim()
          : '${fileName.trim()}.pdf';
      return shareOrDownloadBytes(
        bytes: bytes,
        fileName: normalized.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_'),
        mimeType: mimeType,
        title: title,
        chooserTitle: 'Exportar nota en PDF',
      );
    }
    return invokeNativePdfExport({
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
