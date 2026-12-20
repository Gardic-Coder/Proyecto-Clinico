import 'dart:typed_data';

import 'document_import_models.dart';
import 'docx_text_extractor.dart';
import 'pdf_source.dart';

/// Importador de `.docx` y `.pdf` con fallback OCR para PDF escaneado.
///
/// El orquestador no usa `dart:io` ni plugins: recibe bytes y un [PdfSourceFactory]
/// y un [PdfPageOcr] inyectables. La app nativa inyecta pdfrx + ML Kit; la PWA
/// podrá inyectar el OCR server-AI (#255) sin cambiar validación ni orden.
class DocumentImporter {
  DocumentImporter({
    this.pdfSourceFactory,
    this.pdfOcr,
    this.docxExtractor = const DocxTextExtractor(),
    this.maxBytes = 25 * 1024 * 1024,
  });

  final PdfSourceFactory? pdfSourceFactory;
  final PdfPageOcr? pdfOcr;
  final DocxTextExtractor docxExtractor;
  final int maxBytes;

  static const supportedExtensions = {'docx', 'pdf', 'doc'};

  Future<void> dispose() => pdfOcr?.dispose() ?? Future<void>.value();

  Future<ImportedDocument> importDocument({
    required String fileName,
    required Uint8List bytes,
    DocumentImportProgress? onProgress,
    DocumentImportIsCancelled? isCancelled,
  }) async {
    if (bytes.isEmpty) {
      throw DocumentImportException.emptyDocument;
    }
    if (bytes.length > maxBytes) {
      throw DocumentImportException.tooLarge(maxBytes);
    }

    final extension = _extensionOf(fileName);
    if (extension == 'doc') throw DocumentImportException.legacyDoc;
    if (extension == 'docx') {
      return _importDocx(fileName, bytes, onProgress, isCancelled);
    }
    if (extension == 'pdf') {
      return _importPdf(fileName, bytes, onProgress, isCancelled);
    }
    if (_looksLikePdf(bytes)) {
      return _importPdf(fileName, bytes, onProgress, isCancelled);
    }
    if (_looksLikeZip(bytes)) {
      return _importDocx(fileName, bytes, onProgress, isCancelled);
    }
    throw DocumentImportException.unsupported;
  }

  Future<ImportedDocument> _importDocx(
    String fileName,
    Uint8List bytes,
    DocumentImportProgress? onProgress,
    DocumentImportIsCancelled? isCancelled,
  ) async {
    if (isCancelled?.call() == true) throw const DocumentImportCancelled();
    final page = docxExtractor.extract(bytes);
    if (page.text.trim().isEmpty) throw DocumentImportException.emptyDocument;
    onProgress?.call(1, 1);
    return ImportedDocument(
      fileName: fileName,
      format: DocumentImportFormat.docx,
      pages: [page],
    );
  }

  Future<ImportedDocument> _importPdf(
    String fileName,
    Uint8List bytes,
    DocumentImportProgress? onProgress,
    DocumentImportIsCancelled? isCancelled,
  ) async {
    if (!_looksLikePdf(bytes)) throw DocumentImportException.corruptPdf;
    final factory = pdfSourceFactory;
    final ocr = pdfOcr;
    if (factory == null || ocr == null) {
      throw const DocumentImportException(
        'pdf_engine_unavailable',
        'La extracción de PDF no está disponible en esta plataforma.',
      );
    }

    PdfSource? source;
    try {
      try {
        source = await factory.open(bytes);
      } on DocumentImportException {
        rethrow;
      } on Exception catch (e) {
        if ('$e'.toLowerCase().contains('password')) {
          throw DocumentImportException.pdfProtected;
        }
        throw DocumentImportException.corruptPdf;
      }

      final total = source.pageCount;
      if (total <= 0) throw DocumentImportException.emptyDocument;

      final pages = <ImportedDocumentPage>[];
      for (var i = 0; i < total; i++) {
        if (isCancelled?.call() == true) throw const DocumentImportCancelled();
        String nativeText;
        try {
          nativeText = (await source.readText(i)).trim();
        } catch (_) {
          throw DocumentImportException.corruptPdf;
        }
        if (nativeText.length >= 8) {
          pages.add(
            ImportedDocumentPage(page: i, text: nativeText, usedOcr: false),
          );
        } else {
          final Uint8List image;
          try {
            image = await source.renderJpeg(i);
          } catch (_) {
            throw DocumentImportException.corruptPdf;
          }
          String ocrText;
          try {
            ocrText = (await ocr.recognize(image, page: i)).trim();
          } on DocumentImportException {
            rethrow;
          } catch (_) {
            ocrText = '';
          }
          if (ocrText.isEmpty) {
            throw DocumentImportException(
              'ocr_failed',
              'No se pudo leer la página ${i + 1} del PDF escaneado.',
            );
          }
          pages.add(
            ImportedDocumentPage(page: i, text: ocrText, usedOcr: true),
          );
        }
        onProgress?.call(i + 1, total);
      }

      if (pages.every((p) => p.text.trim().isEmpty)) {
        throw DocumentImportException.emptyDocument;
      }
      return ImportedDocument(
        fileName: fileName,
        format: DocumentImportFormat.pdf,
        pages: pages,
      );
    } finally {
      await source?.close();
    }
  }

  static String _extensionOf(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot < 0 || dot == fileName.length - 1) return '';
    return fileName.substring(dot + 1).toLowerCase();
  }

  static bool _looksLikeZip(Uint8List bytes) =>
      bytes.length >= 4 &&
      bytes[0] == 0x50 &&
      bytes[1] == 0x4B &&
      bytes[2] == 0x03 &&
      bytes[3] == 0x04;

  static bool _looksLikePdf(Uint8List bytes) {
    final limit = bytes.length < 1024 ? bytes.length : 1024;
    final header = String.fromCharCodes(bytes.sublist(0, limit));
    return header.contains('%PDF-');
  }
}
