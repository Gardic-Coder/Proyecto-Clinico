import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/ai/rag/template_anchor_vectorizer.dart';
import 'package:mednexo/geometry/normalized_bbox.dart';
import 'package:mednexo/patients/models/patient.dart';
import 'package:mednexo/templates/models/template_anchor.dart';
import 'package:mednexo/templates/models/template_models.dart';
import 'package:path/path.dart' as p;

class _FakeEmbedder implements AnchorEmbeddingBackend {
  _FakeEmbedder({this.available = true});

  final bool available;
  final List<String> seenInputs = [];

  @override
  bool get isAvailable => available;

  @override
  Future<Float32List?> embedPassage(String redactedText) async {
    seenInputs.add(redactedText);
    return Float32List.fromList([
      redactedText.length.toDouble(),
      0.5,
      0.25,
      0.125,
    ]);
  }
}

String _repoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 8; i++) {
    if (File(p.join(dir.path, 'Makefile')).existsSync()) return dir.path;
    dir = dir.parent;
  }
  return Directory.current.path;
}

void main() {
  late TemplateVersion soap;

  setUpAll(() {
    final seed = jsonDecode(
      File(p.join(_repoRoot(), 'packages/contracts/fixtures/dev-seed.json'))
          .readAsStringSync(),
    ) as Map<String, dynamic>;
    final templates =
        (seed['templates'] as List<dynamic>).cast<Map<String, dynamic>>();
    final soapTpl = templates.firstWhere((t) => t['slug'] == 'soap');
    soap = TemplateVersion.fromJson(
      Map<String, dynamic>.from(
        (soapTpl['versions'] as List<dynamic>).first as Map,
      ),
    );
  });

  const sampleBox = NormalizedBBox(x: 0.1, y: 0.1, w: 0.8, h: 0.2);

  group('TemplateAnchorVectorizer (#243)', () {
    test('al guardar plantilla con DLC activo vectoriza anclas y redacta PHI',
        () async {
      final embedder = _FakeEmbedder(available: true);
      final vectorizer = TemplateAnchorVectorizer(backend: embedder);
      final patient = Patient(
        id: 'pat-243',
        displayName: 'Laura Castillo',
        documentNumber: 'V-18223344',
        createdAt: DateTime.utc(2026, 12, 1),
        updatedAt: DateTime.utc(2026, 12, 1),
      );

      final anchors = [
        const TemplateAnchor(
          id: 'anc-1',
          fieldKey: 'motivo_consulta',
          bbox: sampleBox,
          page: 0,
          exampleText:
              'Paciente Laura Castillo (V-18223344) acude por cefalea intensa.',
          order: 0,
        ),
        const TemplateAnchor(
          id: 'anc-2',
          fieldKey: 'conducta',
          bbox: sampleBox,
          page: 0,
          exampleText: 'Manejo ambulatorio con analgesia.',
          order: 1,
        ),
      ];

      final res = await vectorizer.vectorizeAnchors(
        templateId: 'tpl-custom-1',
        anchors: anchors,
        patient: patient,
      );

      expect(res.skippedWithoutBackend, isFalse);
      expect(res.vectorizedCount, 2);
      expect(res.anchors[0].vectorRef, isNotNull);
      expect(res.anchors[1].vectorRef, isNotNull);
      expect(vectorizer.store.length, 2);

      // Cero PHI enviada al embedder.
      expect(embedder.seenInputs.first, isNot(contains('Laura Castillo')));
      expect(embedder.seenInputs.first, isNot(contains('V-18223344')));
      expect(embedder.seenInputs.first, contains('[PACIENTE_1]'));
    });

    test('editar ejemplo recalcula vector y eliminar ancla borra su vector',
        () async {
      final embedder = _FakeEmbedder(available: true);
      final vectorizer = TemplateAnchorVectorizer(backend: embedder);

      final initial = const TemplateAnchor(
        id: 'anc-edit',
        fieldKey: 'motivo_consulta',
        bbox: sampleBox,
        page: 0,
        exampleText: 'Dolor abdominal agudo',
        order: 0,
      );

      final saved = await vectorizer.vectorizeAnchors(
        templateId: 'tpl-custom-2',
        anchors: [initial],
      );
      final oldRef = saved.anchors.first.vectorRef!;
      expect(vectorizer.store.contains(oldRef), isTrue);

      // Editar ejemplo recalcula el vector y reemplaza vectorRef.
      final edited = await vectorizer.updateAnchorExample(
        templateId: 'tpl-custom-2',
        anchor: saved.anchors.first,
        newExampleText: 'Dolor abdominal en fosa ilíaca derecha de 12h',
      );
      expect(edited.vectorRef, isNotNull);
      expect(edited.vectorRef, isNot(oldRef));
      expect(vectorizer.store.contains(oldRef), isFalse);
      expect(vectorizer.store.contains(edited.vectorRef!), isTrue);

      // Eliminar ancla limpia el vector del almacén.
      final remaining = vectorizer.removeAnchor([edited], 'anc-edit');
      expect(remaining, isEmpty);
      expect(vectorizer.store.length, 0);
    });

    test('sin DLC instalado no bloquea creación ni guardado de la plantilla',
        () async {
      final embedder = _FakeEmbedder(available: false);
      final vectorizer = TemplateAnchorVectorizer(backend: embedder);

      const anchors = [
        TemplateAnchor(
          id: 'anc-offline',
          fieldKey: 'motivo_consulta',
          bbox: sampleBox,
          page: 0,
          exampleText: 'Control de presión arterial',
          order: 0,
        ),
      ];

      final res = await vectorizer.vectorizeAnchors(
        templateId: 'tpl-custom-3',
        anchors: anchors,
      );

      expect(res.skippedWithoutBackend, isTrue);
      expect(res.vectorizedCount, 0);
      expect(res.anchors.length, 1);
      expect(res.anchors.first.exampleText, 'Control de presión arterial');
      expect(embedder.seenInputs, isEmpty);
    });

    test('sugiere campo/sección destino a partir del ejemplo etiquetado', () {
      final vectorizer = TemplateAnchorVectorizer();
      final suggestion = vectorizer.suggestTarget(
        'Motivo de consulta: Control de hipertensión',
        soap,
      );
      expect(suggestion, isNotNull);
      expect(suggestion!.fieldKey, 'motivo_consulta');
    });
  });
}
