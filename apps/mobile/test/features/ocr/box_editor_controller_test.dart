import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/ai/local_ocr_service.dart';
import 'package:mednexo/features/ocr/box_editor/box_editor_controller.dart';
import 'package:mednexo/features/ocr/box_editor/box_editor_store.dart';
import 'package:mednexo/features/ocr/box_editor/editable_box.dart';
import 'package:mednexo/features/ocr/box_editor/ocr_result_boxes.dart';
import 'package:mednexo/geometry/normalized_bbox.dart';
import 'package:mednexo/platform/secure/keystore_secure_store.dart';

EditableBox _box(
  String id, {
  double x = 0.1,
  double y = 0.1,
  double w = 0.2,
  double h = 0.1,
  int page = 0,
  String text = 'texto',
}) =>
    EditableBox(
      id: id,
      text: text,
      bbox: NormalizedBBox(x: x, y: y, w: w, h: h),
      page: page,
    );

void main() {
  group('BoxEditorController', () {
    test('mueve y recorta dentro de 0..1', () {
      final controller = BoxEditorController(initial: [_box('a')]);

      controller.moveBy('a', -5, -5);
      expect(controller.boxes.single.bbox.x, 0);
      expect(controller.boxes.single.bbox.y, 0);

      controller.moveBy('a', 5, 5);
      expect(controller.boxes.single.bbox.x, closeTo(0.8, 1e-9));
      expect(controller.boxes.single.bbox.y, closeTo(0.9, 1e-9));
    });

    test('redimensiona respetando el tamaño mínimo', () {
      final controller = BoxEditorController(initial: [_box('a')])
        ..select('a');

      controller.resizeSelected(BoxResizeCorner.bottomRight, -10, -10);

      final bbox = controller.boxes.single.bbox;
      expect(bbox.w, closeTo(BoxEditorController.minBoxSize, 1e-9));
      expect(bbox.h, closeTo(BoxEditorController.minBoxSize, 1e-9));
      expect(bbox.isValid, isTrue);
    });

    test('un gesto continuo genera un solo paso de undo', () {
      final controller = BoxEditorController(initial: [_box('a')]);

      controller.beginGesture();
      controller.moveBy('a', 0.1, 0, record: false);
      controller.moveBy('a', 0.1, 0, record: false);
      controller.endGesture();

      expect(controller.boxes.single.bbox.x, closeTo(0.3, 1e-9));
      controller.undo();
      expect(controller.boxes.single.bbox.x, closeTo(0.1, 1e-9));
    });

    test('fusiona con la siguiente caja y conserva la unión', () {
      final controller = BoxEditorController(
        initial: [
          _box('a', x: 0.1, y: 0.1, w: 0.2, h: 0.1, text: 'Hemo'),
          _box('b', x: 0.4, y: 0.2, w: 0.2, h: 0.1, text: 'globina'),
        ],
      )..select('a');

      expect(controller.mergeSelectedWithNext(), isTrue);

      expect(controller.boxes, hasLength(1));
      final merged = controller.boxes.single;
      expect(merged.text, 'Hemo globina');
      expect(merged.bbox.x, 0.1);
      expect(merged.bbox.y, 0.1);
      expect(merged.bbox.w, closeTo(0.5, 1e-9));
      expect(merged.bbox.h, closeTo(0.2, 1e-9));

      controller.undo();
      expect(controller.boxes, hasLength(2));
      controller.redo();
      expect(controller.boxes, hasLength(1));
    });

    test('no fusiona cajas de páginas distintas', () {
      final controller = BoxEditorController(
        initial: [_box('a'), _box('b', page: 1)],
      )..select('a');

      expect(controller.mergeSelectedWithNext(), isFalse);
      expect(controller.boxes, hasLength(2));
    });

    test('divide por el eje mayor y reparte el texto', () {
      final controller = BoxEditorController(
        initial: [
          _box('a', x: 0.1, y: 0.1, w: 0.4, h: 0.1, text: 'uno dos tres'),
        ],
      )..select('a');

      expect(controller.splitSelected(), isTrue);
      expect(controller.boxes, hasLength(2));

      final first = controller.boxes[0];
      final second = controller.boxes[1];
      expect(first.bbox.w, closeTo(0.2, 1e-9));
      expect(second.bbox.x, closeTo(0.3, 1e-9));
      expect(first.text, 'uno dos');
      expect(second.text, 'tres');
      expect(second.id, isNot(first.id));

      controller.undo();
      expect(controller.boxes, hasLength(1));
      expect(controller.boxes.single.text, 'uno dos tres');
    });

    test('reetiqueta y asigna campo, con undo/redo', () {
      final controller = BoxEditorController(initial: [_box('a')])
        ..select('a');

      controller.relabelSelected(
        label: 'Hemoglobina',
        fieldKey: 'hemoglobina',
      );

      final box = controller.boxes.single;
      expect(box.label, 'Hemoglobina');
      expect(box.fieldKey, 'hemoglobina');
      expect(box.sectionKey, isNull);

      controller.undo();
      expect(controller.boxes.single.label, '');
      expect(controller.boxes.single.fieldKey, isNull);

      controller.redo();
      expect(controller.boxes.single.fieldKey, 'hemoglobina');

      controller.relabelSelected(label: 'Sección', sectionKey: 'lab');
      expect(controller.boxes.single.fieldKey, isNull);
      expect(controller.boxes.single.sectionKey, 'lab');
    });

    test('serializa y reconstruye coordenadas normalizadas', () {
      final box = _box('a', x: 0.123, y: 0.456, w: 0.25, h: 0.125)
          .copyWith(label: 'Etiqueta', fieldKey: 'campo');

      final restored = EditableBox.fromJson(box.toJson());

      expect(restored, box);
      expect(restored.bbox.isValid, isTrue);
    });
  });

  group('Persistencia', () {
    test('InMemoryBoxEditorStore reconstruye al reabrir', () async {
      final store = InMemoryBoxEditorStore();
      final boxes = [_box('a'), _box('b', x: 0.5)];

      await store.save('doc-1', boxes);
      final loaded = await store.load('doc-1');

      expect(loaded, boxes);
      expect(await store.load('otro'), isNull);
    });

    test('SecureBoxEditorStore usa el almacén seguro y tolera corrupción',
        () async {
      final kv = InMemorySecureKeyValueStore();
      final store = SecureBoxEditorStore(kv);

      await store.save('doc-1', [_box('a')]);
      expect(
        kv.debugSnapshot[SecureBoxEditorStore.storageKeyFor('doc-1')],
        contains('"version":1'),
      );
      expect(await store.load('doc-1'), hasLength(1));

      await kv.write(
        SecureBoxEditorStore.storageKeyFor('doc-2'),
        '{no-es-json',
      );
      expect(await store.load('doc-2'), isNull);

      await store.delete('doc-1');
      expect(await store.load('doc-1'), isNull);
    });
  });

  group('Conversión desde OCR (#27)', () {
    test('convierte líneas con bbox válido y descarta las demás', () {
      const result = LocalOcrResult(
        text: 'Hemo',
        rawText: 'Hemo',
        blocks: [
          LocalOcrBlock(
            text: 'Hemo',
            left: 0,
            top: 0,
            right: 100,
            bottom: 50,
            page: 2,
            lines: [
              LocalOcrLine(
                text: 'Hemo',
                left: 0,
                top: 0,
                right: 100,
                bottom: 50,
                page: 2,
                bbox: NormalizedBBox(x: 0.1, y: 0.2, w: 0.3, h: 0.1),
                confidence: 0.8,
              ),
              LocalOcrLine(
                text: 'sin bbox',
                left: 0,
                top: 0,
                right: 10,
                bottom: 10,
                page: 2,
              ),
            ],
          ),
        ],
        lineCount: 2,
        preprocessMs: 1,
        ocrMs: 2,
        totalMs: 3,
        imageWidth: 100,
        imageHeight: 100,
        engine: 'test',
        page: 2,
      );

      final boxes = boxesFromOcrResult(result);

      expect(boxes, hasLength(1));
      expect(boxes.single.page, 2);
      expect(boxes.single.text, 'Hemo');
      expect(boxes.single.confidence, 0.8);
      expect(boxes.single.bbox, const NormalizedBBox(
        x: 0.1,
        y: 0.2,
        w: 0.3,
        h: 0.1,
      ));
    });
  });
}
