import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mednexo/features/ocr/box_editor/box_editor_store.dart';
import 'package:mednexo/features/ocr/box_editor/box_target.dart';
import 'package:mednexo/features/ocr/box_editor/editable_box.dart';
import 'package:mednexo/features/ocr/box_editor/ocr_box_editor_screen.dart';
import 'package:mednexo/geometry/normalized_bbox.dart';

final Uint8List _imageBytes = Uint8List.fromList(
  img.encodePng(img.Image(width: 100, height: 100)),
);

EditableBox _box(
  String id,
  String text, {
  double x = 0.1,
  double y = 0.1,
  double w = 0.3,
  double h = 0.15,
}) => EditableBox(
  id: id,
  text: text,
  bbox: NormalizedBBox(x: x, y: y, w: w, h: h),
);

Widget _screen({
  required BoxEditorStore store,
  List<EditableBox> initial = const [],
  ValueChanged<List<EditableBox>>? onSaved,
}) => MaterialApp(
  home: OcrBoxEditorScreen(
    documentId: 'doc-1',
    imageBytes: _imageBytes,
    imageWidth: 100,
    imageHeight: 100,
    initialBoxes: initial,
    store: store,
    onSaved: onSaved,
    targets: const [
      BoxTargetOption(
        key: 'hemoglobina',
        label: 'Hemoglobina',
        kind: BoxTargetKind.field,
      ),
      BoxTargetOption(
        key: 'laboratorio',
        label: 'Laboratorio',
        kind: BoxTargetKind.section,
      ),
    ],
  ),
);

void main() {
  testWidgets('selecciona, reetiqueta y deshace', (tester) async {
    final store = InMemoryBoxEditorStore();
    await tester.pumpWidget(
      _screen(
        store: store,
        initial: [_box('a', 'Hemo'), _box('b', 'Glucosa', x: 0.5)],
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Hemo').first);
    await tester.pump();

    expect(find.textContaining('Caja 1 de 2'), findsOneWidget);

    await tester.tap(find.text('Reetiquetar'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Hemoglobina');
    await tester.tap(find.text('Aplicar'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Hemoglobina'), findsWidgets);
    expect(find.textContaining('Hemoglobina · seleccionada'), findsOneWidget);

    await tester.tap(find.byTooltip('Deshacer'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Hemoglobina · seleccionada'), findsNothing);
    expect(find.textContaining('Hemo'), findsWidgets);
  });

  testWidgets('arrastra, guarda y reconstruye al reabrir', (tester) async {
    final store = InMemoryBoxEditorStore();
    await tester.pumpWidget(
      _screen(
        store: store,
        initial: [_box('a', 'Hemo'), _box('b', 'Glucosa', x: 0.5)],
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Hemo').first);
    await tester.pump();

    await tester.drag(find.textContaining('Hemo').first, const Offset(30, 15));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Guardar'));
    await tester.pumpAndSettle();

    final saved = await store.load('doc-1');
    expect(saved, isNotNull);
    expect(saved!.first.bbox.x, greaterThan(0.1));
    expect(saved.first.bbox.y, greaterThan(0.1));

    // Reabrir con el mismo documento: se reconstruyen las cajas guardadas.
    await tester.pumpWidget(_screen(store: store));
    await tester.pumpAndSettle();

    expect(find.text('Hemo'), findsWidgets);
    expect(find.textContaining('Caja 1 de 2'), findsOneWidget);
  });

  testWidgets('redimensiona con el tirador y persiste el nuevo tamaño', (
    tester,
  ) async {
    final store = InMemoryBoxEditorStore();
    await tester.pumpWidget(
      _screen(store: store, initial: [_box('a', 'Hemo')]),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Hemo').first);
    await tester.pump();

    final boxFinder = find.byKey(const ValueKey('ocr-box-a'));
    expect(boxFinder, findsOneWidget);
    final rect = tester.getRect(boxFinder);

    final gesture = await tester.startGesture(
      rect.bottomRight - const Offset(6, 6),
    );
    await gesture.moveBy(const Offset(30, 20));
    await tester.pump();
    await gesture.moveBy(const Offset(20, 15));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Guardar'));
    await tester.pumpAndSettle();

    final saved = await store.load('doc-1');
    expect(saved!.single.bbox.w, greaterThan(0.3));
    expect(saved.single.bbox.h, greaterThan(0.15));
    expect(saved.single.bbox.isValid, isTrue);
  });

  testWidgets('teclado: flecha mueve la caja seleccionada', (tester) async {
    final store = InMemoryBoxEditorStore();
    await tester.pumpWidget(
      _screen(store: store, initial: [_box('a', 'Hemo')]),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Hemo').first);
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Guardar'));
    await tester.pumpAndSettle();

    final saved = await store.load('doc-1');
    expect(saved!.single.bbox.x, greaterThan(0.1));
  });

  testWidgets('expone etiquetas de accesibilidad con posición y tamaño', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final store = InMemoryBoxEditorStore();
    await tester.pumpWidget(
      _screen(store: store, initial: [_box('a', 'Hemo')]),
    );
    await tester.pumpAndSettle();

    expect(
      find.bySemanticsLabel(RegExp(r'Caja 1: Hemo\. Página 1\. X 10%')),
      findsOneWidget,
    );

    handle.dispose();
  });
}
