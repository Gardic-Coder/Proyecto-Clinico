import 'dart:typed_data';

import 'template_reference_models.dart';

/// En PWA el OCR de la plantilla llega del pipeline server-AI (#255).
class ServerTemplateOcrProvider implements TemplateOcrProvider {
  @override
  Future<TemplateOcrReference> recognize(Uint8List imageBytes) {
    throw UnsupportedError(
      'El OCR server-side para la PWA llega con #255. Mientras tanto, crea '
      'la plantilla desde texto o usa la app nativa.',
    );
  }
}

TemplateOcrProvider createTemplateOcrProvider() =>
    ServerTemplateOcrProvider();
