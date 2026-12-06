import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mednexo/features/ocr/box_editor/editable_box.dart';
import 'package:mednexo/features/templates/visual_creator/template_builder.dart';
import 'package:mednexo/features/templates/visual_creator/template_reference_models.dart';
import 'package:mednexo/features/templates/visual_creator/visual_template_creator_screen.dart';
import 'package:mednexo/geometry/normalized_bbox.dart';
import 'package:mednexo/templates/models/template_models.dart';
import 'package:mednexo/templates/registry/template_registry.dart';
import 'package:mednexo/templates/registry/template_store.dart';

final Uint8List _imageBytes = Uint8List.fromList(
  img.encodePng(img.Image(width: 100, height: 100)),
);

const _sections = [
  TemplateSectionDraft(key: 'motivo', title: 'Motivo'),
  TemplateSectionDraft(key: 'examen', title: 'Examen físico'),
  TemplateSectionDraft(key: 'plan', title: 'Plan'),
];

EditableBox _box(String id, String text, int index, String? sectionKey) =>
    EditableBox(
      id: id,
      text: text,
      page: 0,
      sectionKey: sectionKey,
      bbox: NormalizedBBox(
        x: 0.1,
        y: 0.1 + index * 0.2,
        w: 0.4,
        h: 0.12,
      ),
    );

class _FakeOcrProvider implements TemplateOcrProvider {
  _FakeOcrProvider(this.boxes);

  final List<EditableBox> boxes;

  @override
  Future<TemplateOcrReference> recognize(Uint8List imageBytes) async {
    return TemplateOcrReference(
      imageWidth: 100,
      imageHeight: 100,
      text: boxes.map((b) => b.text).join('\n'),
      boxes: boxes,
    );
  }
}

void main() {
  group('buildTemplateFromVisualReference', () {
    test('crea secciones, campos y anclas con ejemplo y bbox normalizado', () {
      final boxes = [
        _box('a', 'Dolor abdominal', 0, 'motivo'),
        _box('b', 'Abdomen blando', 1, 'examen'),
        _box('c', 'Analítica y control', 2, 'plan'),
      ];

      final template = buildTemplateFromVisualReference(
        title: 'Historia de laboratorio',
        description: 'Creada desde foto',
        sections: _sections,
        boxes: boxes,
        now: DateTime.utc(2026, 12, 6),
      );

      final version = template.activeVersion!;
      expect(template.origin, TemplateOrigin.user);
      expect(version.title, 'Historia de laboratorio');
      expect(version.sections, hasLength(3));
      expect(version.fields, hasLength(3));
      expect(version.anchors, hasLength(3));
      expect(version.anchors.map((a) => a.exampleText), [
        'Dolor abdominal',
        'Abdomen blando',
        'Analítica y control',
      ]);
      expect(version.anchors.every((a) => a.bbox.isValid), isTrue);
      expect(version.anchors.every((a) => a.page == 1), isTrue);
      expect(version.fieldsForSection('motivo'), hasLength(1));
      expect(version.fieldByKey('plan'), isNotNull);

      final reopened = TemplateVersion.fromJsonString(version.toJsonString());
      expect(reopened.anchors, version.anchors);
      expect(reopened.anchors.first.exampleText, 'Dolor abdominal');
    });

    test('exige 3 secciones y una caja por sección', () {
      expect(
        () => buildTemplateFromVisualReference(
          title: 'X',
          sections: const [
            TemplateSectionDraft(key: 'uno', title: 'Uno'),
          ],
          boxes: const [],
        ),
        throwsA(isA<TemplateBuildException>()),
      );

      expect(
        () => buildTemplateFromVisualReference(
          title: 'X',
          sections: _sections,
          boxes: [
            _box('a', 'Solo motivo', 0, 'motivo'),
            _box('b', 'Otra de motivo', 1, 'motivo'),
            _box('c', 'Tercera de motivo', 2, 'motivo'),
          ],
        ),
        throwsA(
          isA<TemplateBuildException>().having(
            (e) => e.message,
            'message',
            contains('Examen físico'),
          ),
        ),
      );
    });

    test('descarta cajas de sección desconocida', () {
      final boxes = [
        _box('a', 'Motivo', 0, 'motivo'),
        _box('b', 'Examen', 1, 'examen'),
        _box('c', 'Plan', 2, 'plan'),
        _box('d', 'Otra sección', 3, 'desconocida'),
      ];

      final template = buildTemplateFromVisualReference(
        title: 'Plantilla',
        sections: _sections,
        boxes: boxes,
      );

      expect(template.activeVersion!.anchors, hasLength(3));
    });
  });

  group('Flujo del creador visual', () {
    testWidgets('foto + 3 secciones + guardado y reapertura', (tester) async {
      tester.view.physicalSize = const Size(900, 1500);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = MemoryTemplateStore();
      final registry = TemplateRegistry(userStore: store);
      final boxes = [
        _box('l1', 'Dolor abdominal', 0, null),
        _box('l2', 'Abdomen blando', 1, null),
        _box('l3', 'Control en 2 semanas', 2, null),
      ];
      Template? created;

      await tester.pumpWidget(
        MaterialApp(
          home: VisualTemplateCreatorScreen(
            registry: registry,
            ocrProvider: _FakeOcrProvider(boxes),
            pickImage: () async => _imageBytes,
            onCreated: (template) => created = template,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextField).at(0),
        'Historia de laboratorio',
      );
      await tester.tap(find.text('Elegir foto y detectar texto'));
      await tester.pumpAndSettle();

      expect(find.textContaining('3 líneas detectadas'), findsOneWidget);

      await tester.tap(find.text('Ir a recuadros'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Asignar en orden'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Continuar'));
      await tester.pumpAndSettle();

      expect(find.textContaining('3 secciones'), findsOneWidget);
      expect(find.textContaining('3 anclas'), findsOneWidget);
      expect(find.text('Dolor abdominal'), findsWidgets);

      await tester.tap(find.text('Guardar plantilla'));
      await tester.pumpAndSettle();

      expect(created, isNotNull);
      expect(created!.activeVersion!.anchors, hasLength(3));

      final reloaded = TemplateRegistry(userStore: store);
      await reloaded.loadAll();
      final persisted = reloaded.byId(created!.id);
      expect(persisted, isNotNull);
      final anchors = persisted!.activeVersion!.anchors;
      expect(anchors, hasLength(3));
      expect(anchors.every((a) => a.bbox.isValid), isTrue);
      expect(
        anchors.map((a) => a.exampleText),
        containsAll(
          ['Dolor abdominal', 'Abdomen blando', 'Control en 2 semanas'],
        ),
      );
    });

    testWidgets('texto de referencia crea plantilla sin anclas', (tester) async {
      tester.view.physicalSize = const Size(900, 1500);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = MemoryTemplateStore();
      final registry = TemplateRegistry(userStore: store);
      Template? created;

      await tester.pumpWidget(
        MaterialApp(
          home: VisualTemplateCreatorScreen(
            registry: registry,
            onCreated: (template) => created = template,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).at(0), 'Plantilla texto');
      await tester.tap(find.text('Texto'));
      await tester.pumpAndSettle();

      final fields = find.byType(TextField);
      await tester.enterText(
        fields.last,
        'Motivo: dolor\nExamen: normal\nPlan: control',
      );
      await tester.tap(find.text('Generar plantilla'));
      await tester.pumpAndSettle();

      expect(find.textContaining('3 secciones'), findsOneWidget);
      await tester.tap(find.text('Guardar plantilla'));
      await tester.pumpAndSettle();

      expect(created, isNotNull);
      expect(created!.activeVersion!.anchors, isEmpty);
      expect(created!.activeVersion!.sections, hasLength(3));
      expect(created!.activeVersion!.sourceText, contains('Motivo'));
    });
  });
}
