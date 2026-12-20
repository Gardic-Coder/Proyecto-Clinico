import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:pdfrx/pdfrx.dart';

import 'document_import_models.dart';
import 'pdf_source.dart';

/// Implementación de [PdfSourceFactory] sobre pdfrx/PDFium.
class PdfrxPdfSourceFactory implements PdfSourceFactory {
  const PdfrxPdfSourceFactory();

  @override
  Future<PdfSource> open(Uint8List bytes) async {
    await pdfrxFlutterInitialize();
    try {
      final document = await PdfDocument.openData(
        bytes,
        sourceName: 'import.pdf',
      );
      return _PdfrxSource(document);
    } on PdfPasswordException {
      throw DocumentImportException.pdfProtected;
    } on Exception {
      throw DocumentImportException.corruptPdf;
    }
  }
}

class _PdfrxSource implements PdfSource {
  _PdfrxSource(this._document);

  final PdfDocument _document;

  @override
  int get pageCount => _document.pages.length;

  @override
  Future<String> readText(int page) async {
    final raw = await _document.pages[page].loadText();
    return raw?.fullText ?? '';
  }

  @override
  Future<Uint8List> renderJpeg(int page, {int maxDimensionPx = 2048}) async {
    final pdfPage = _document.pages[page];
    await pdfPage.ensureLoaded();

    // ~150 dpi, sin superar el presupuesto de píxeles por página.
    final longest = math.max(pdfPage.width, pdfPage.height);
    final scale = longest <= 0
        ? 1.0
        : math.min(
            math.min(maxDimensionPx / longest, 150 / 72),
            2.2,
          );
    final width = math.max(1, (pdfPage.width * scale).round());
    final height = math.max(1, (pdfPage.height * scale).round());

    final image = await pdfPage.render(
      width: width,
      height: height,
      fullWidth: pdfPage.width,
      fullHeight: pdfPage.height,
    );
    if (image == null) throw DocumentImportException.corruptPdf;
    try {
      final decoded = image.createImageNF(
        pixelSizeThreshold: maxDimensionPx,
      );
      return Uint8List.fromList(img.encodeJpg(decoded, quality: 88));
    } finally {
      image.dispose();
    }
  }

  @override
  Future<void> close() => _document.dispose();
}
