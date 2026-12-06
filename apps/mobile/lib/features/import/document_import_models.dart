import 'dart:typed_data';

/// Formatos de documento que el importador procesa.
enum DocumentImportFormat {
  docx('Word (.docx)'),
  pdf('PDF');

  const DocumentImportFormat(this.label);

  final String label;
}

/// Página extraída de un documento, en orden de lectura.
class ImportedDocumentPage {
  const ImportedDocumentPage({
    required this.page,
    required this.text,
    required this.usedOcr,
  });

  /// Índice 0-based.
  final int page;
  final String text;
  final bool usedOcr;

  int get pageNumber => page + 1;
}

/// Documento listo para convertirse en nota editable.
class ImportedDocument {
  const ImportedDocument({
    required this.fileName,
    required this.format,
    required this.pages,
  });

  final String fileName;
  final DocumentImportFormat format;
  final List<ImportedDocumentPage> pages;

  String get text => pages
      .map((p) => p.text.trim())
      .where((text) => text.isNotEmpty)
      .join('\n\n');

  bool get usedOcr => pages.any((p) => p.usedOcr);

  int get pageCount => pages.length;
}

/// Error accionable del importador. [code] es estable para tests y telemetría.
class DocumentImportException implements Exception {
  const DocumentImportException(this.code, this.message);

  final String code;
  final String message;

  static const unsupported = DocumentImportException(
    'unsupported_type',
    'Solo se admiten archivos .docx y .pdf. El formato .doc antiguo no es '
    'compatible: guárdalo como .docx o PDF y vuelve a intentarlo.',
  );

  static const legacyDoc = DocumentImportException(
    'legacy_doc',
    'El formato .doc antiguo no se puede leer con seguridad. Abre el archivo '
    'en Word o LibreOffice, guárdalo como .docx o PDF y vuelve a intentarlo.',
  );

  static const docxProtected = DocumentImportException(
    'docx_protected',
    'El documento .docx está protegido o cifrado. Quita la contraseña y '
    'expórtalo de nuevo como .docx.',
  );

  static const pdfProtected = DocumentImportException(
    'pdf_protected',
    'El PDF está protegido con contraseña. Desbloquéalo y vuelve a importarlo.',
  );

  static const corruptDocx = DocumentImportException(
    'corrupt_docx',
    'No se pudo leer el .docx: está dañado o no contiene texto de Word.',
  );

  static const corruptPdf = DocumentImportException(
    'corrupt_pdf',
    'No se pudo abrir el PDF: el archivo está dañado o no es un PDF válido.',
  );

  static const emptyDocument = DocumentImportException(
    'empty_document',
    'El documento no contiene texto que se pueda importar.',
  );

  static const ocrFailed = DocumentImportException(
    'ocr_failed',
    'El PDF parece escaneado y el OCR no pudo leer sus páginas.',
  );

  static DocumentImportException tooLarge(int maxBytes) => DocumentImportException(
        'too_large',
        'El archivo supera el límite de ${(maxBytes / (1024 * 1024)).round()} MB.',
      );

  @override
  String toString() => 'DocumentImportException($code): $message';
}

/// Cancelación explícita del usuario; no es un error que deba mostrarse.
class DocumentImportCancelled implements Exception {
  const DocumentImportCancelled();

  @override
  String toString() => 'DocumentImportCancelled';
}

typedef DocumentImportProgress = void Function(int completed, int total);
typedef DocumentImportIsCancelled = bool Function();

/// Motor OCR de una página PDF renderizada a imagen.
abstract class PdfPageOcr {
  Future<String> recognize(Uint8List imageBytes, {required int page});

  Future<void> dispose() async {}
}
