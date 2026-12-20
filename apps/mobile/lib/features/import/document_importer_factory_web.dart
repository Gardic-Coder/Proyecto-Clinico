import 'dart:typed_data';

import 'document_import_models.dart';
import 'document_importer.dart';
import 'pdfrx_pdf_source.dart';

/// OCR de PDF escaneado en la PWA: pendiente del pipeline server-AI (#255).
class _WebPdfOcr implements PdfPageOcr {
  @override
  Future<String> recognize(Uint8List imageBytes, {required int page}) async {
    throw const DocumentImportException(
      'web_ocr_unavailable',
      'El OCR de PDF escaneado en la PWA llegará con el pipeline server-AI '
      '(#255). Mientras tanto, usa un PDF con texto o importa las fotos desde '
      'la app móvil.',
    );
  }

  @override
  Future<void> dispose() async {}
}

DocumentImporter createDocumentImporter() => DocumentImporter(
      pdfSourceFactory: const PdfrxPdfSourceFactory(),
      pdfOcr: _WebPdfOcr(),
    );
