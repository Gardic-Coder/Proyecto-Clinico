import 'dart:typed_data';

/// Documento PDF abierto por un motor concreto (pdfrx en producción).
abstract class PdfSource {
  int get pageCount;

  /// Texto nativo de la página o cadena vacía si no tiene capa de texto.
  Future<String> readText(int page);

  /// Renderiza la página a JPEG para el fallback OCR.
  Future<Uint8List> renderJpeg(int page, {int maxDimensionPx = 2048});

  Future<void> close();
}

abstract class PdfSourceFactory {
  Future<PdfSource> open(Uint8List bytes);
}
