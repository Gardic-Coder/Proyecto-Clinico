import 'dart:typed_data';

import '../../ocr/box_editor/editable_box.dart';

/// Resultado del OCR usado como referencia para crear una plantilla.
class TemplateOcrReference {
  const TemplateOcrReference({
    required this.imageWidth,
    required this.imageHeight,
    required this.text,
    required this.boxes,
  });

  final int imageWidth;
  final int imageHeight;
  final String text;
  final List<EditableBox> boxes;
}

/// OCR inyectable para que el creador visual funcione en nativo y web.
///
/// Nativo usa ML Kit on-device (#27); la PWA debe inyectar el OCR server-side
/// (#255) sin arrastrar ML Kit al grafo web.
abstract interface class TemplateOcrProvider {
  Future<TemplateOcrReference> recognize(Uint8List imageBytes);
}

/// Borrador de sección mientras el usuario compone la plantilla.
class TemplateSectionDraft {
  const TemplateSectionDraft({required this.key, required this.title});

  final String key;
  final String title;
}
