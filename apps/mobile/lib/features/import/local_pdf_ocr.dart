import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import '../../ai/local_ocr_service.dart';
import 'document_import_models.dart';

/// OCR local (ML Kit) para páginas PDF renderizadas.
///
/// Escribe la imagen renderizada en un temporal propio, ejecuta el OCR y lo
/// borra en `finally`; nunca deja la página escaneada en disco.
class LocalPdfPageOcr implements PdfPageOcr {
  LocalPdfPageOcr({LocalOcrService? service})
      : _service = service ?? LocalOcrService();

  final LocalOcrService _service;

  @override
  Future<String> recognize(Uint8List imageBytes, {required int page}) async {
    final dir = await getTemporaryDirectory();
    final file = File(
      '${dir.path}/mednexo-import-${DateTime.now().microsecondsSinceEpoch}-$page.jpg',
    );
    try {
      await file.writeAsBytes(imageBytes, flush: true);
      final result = await _service.recognizeFile(file, page: page);
      return result.text;
    } finally {
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {
        // Mejor esfuerzo: no debe romper la importación.
      }
    }
  }

  @override
  Future<void> dispose() => _service.dispose();
}
