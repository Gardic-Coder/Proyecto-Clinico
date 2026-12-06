import '../../../ai/local_ocr_service.dart';
import 'editable_box.dart';

/// Convierte la salida de `LocalOcrService` (#27) en cajas editables (#202).
///
/// Solo se incluyen líneas con bbox normalizado válido; las que no lo tengan
/// se descartan para no mostrar recuadros inventados. Este archivo importa el
/// servicio nativo de ML Kit y no debe entrar en el grafo web.
List<EditableBox> boxesFromOcrResult(LocalOcrResult result) {
  final boxes = <EditableBox>[];
  var index = 0;
  for (final line in result.lines) {
    final bbox = line.bbox;
    if (bbox == null || !bbox.isValid || line.text.trim().isEmpty) continue;
    boxes.add(
      EditableBox(
        id: 'ocr-p${result.page}-l$index',
        text: line.text.trim(),
        bbox: bbox,
        page: result.page,
        confidence: line.confidence,
      ),
    );
    index++;
  }
  return boxes;
}
