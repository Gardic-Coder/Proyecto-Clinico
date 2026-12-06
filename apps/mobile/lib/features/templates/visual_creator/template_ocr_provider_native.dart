import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../ai/local_ocr_service.dart';
import '../../ocr/box_editor/ocr_result_boxes.dart';
import 'template_reference_models.dart';

/// OCR on-device con ML Kit para el creador visual en Android/iOS.
class MlKitTemplateOcrProvider implements TemplateOcrProvider {
  MlKitTemplateOcrProvider({LocalOcrService? service})
      : _service = service ?? LocalOcrService();

  final LocalOcrService _service;

  @override
  Future<TemplateOcrReference> recognize(Uint8List imageBytes) async {
    final tempDir = await getTemporaryDirectory();
    final file = File(
      p.join(
        tempDir.path,
        'mednexo-template-${DateTime.now().microsecondsSinceEpoch}.jpg',
      ),
    );
    try {
      await file.writeAsBytes(imageBytes, flush: true);
      final result = await _service.recognizeFile(
        file,
        config: const LocalOcrConfig(maxDimensionPx: 2048),
      );
      return TemplateOcrReference(
        imageWidth: result.imageWidth,
        imageHeight: result.imageHeight,
        text: result.text,
        boxes: boxesFromOcrResult(result),
      );
    } finally {
      if (await file.exists()) {
        try {
          await file.delete();
        } catch (_) {
          // Mejor esfuerzo al limpiar la imagen temporal.
        }
      }
      await _service.dispose();
    }
  }
}

TemplateOcrProvider createTemplateOcrProvider() =>
    MlKitTemplateOcrProvider();
