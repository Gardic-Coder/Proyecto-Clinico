import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/ai/field_mapping.dart';
import 'package:mednexo/features/notebook/notebook_controller.dart';
import 'package:mednexo/templates/models/field_definition.dart';
import 'package:mednexo/templates/models/field_type.dart';
import 'package:mednexo/templates/models/note_models.dart';
import 'package:mednexo/templates/models/template_models.dart';

final _now = DateTime.utc(2026, 12, 6, 10);

TemplateVersion _version() => TemplateVersion(
      id: 'ver-1',
      templateId: 'tpl-1',
      version: 1,
      title: 'Nota',
      createdAt: _now,
      fields: const [
        FieldDefinition(
          key: 'subjetivo',
          label: 'Subjetivo',
          order: 1,
          type: FieldType.multiline,
        ),
        FieldDefinition(
          key: 'plan',
          label: 'Plan',
          order: 2,
          type: FieldType.multiline,
        ),
      ],
    );

Note _note() => Note(
      id: 'n1',
      patientId: 'p1',
      templateId: 'tpl-1',
      templateVersion: 1,
      title: 'Nota',
      status: NoteStatus.draft,
      values: const [],
      createdAt: _now,
      updatedAt: _now,
    );

class _FakeBackend implements FieldMapBackend {
  _FakeBackend({this.suggest = true});

  final bool suggest;
  var calls = 0;

  @override
  String get id => 'fake-v1';

  @override
  Set<FieldMapCapability> get capabilities => const {FieldMapCapability.heuristic};

  @override
  bool get requiresNetwork => false;

  @override
  Future<FieldMapResult> map(FieldMapRequest request) async {
    calls++;
    final fragments = request.fragments;
    final suggestions = <FieldMapSuggestion>[];
    if (suggest && fragments.isNotEmpty) {
      suggestions.add(
        FieldMapSuggestion(
          fieldKey: 'subjetivo',
          value: fragments[0].text,
          confidence: 0.92,
          strategy: 'fake',
          fragmentId: fragments[0].id,
        ),
      );
    }
    if (suggest && fragments.length > 1) {
      suggestions.add(
        FieldMapSuggestion(
          fieldKey: 'plan',
          value: fragments[1].text,
          confidence: 0.55,
          strategy: 'fake',
          fragmentId: fragments[1].id,
        ),
      );
    }
    return FieldMapResult(
      suggestions: suggestions,
      unmappedFragments: const [],
      latencyUs: 1100,
      backendId: id,
    );
  }
}

NotebookController _controller(_FakeBackend backend) => NotebookController(
      note: _note(),
      template: _version(),
      fragments: const [],
      backend: backend,
    );

void main() {
  group('NotebookController', () {
    test('importa texto, asigna sugerencias altas y marca las dudosas', () async {
      final backend = _FakeBackend();
      final controller = _controller(backend);

      await controller.importText('Dolor torácico\nControl en 7 días');

      expect(backend.calls, 1);
      expect(controller.fragments, hasLength(2));
      expect(controller.fragments.first.fieldKey, 'subjetivo');
      expect(controller.fragments.last.fieldKey, isNull,
          reason: 'confianza 0.55 no debe autoasignarse');
      expect(controller.confidenceFor(controller.fragments.first), 0.92);
      expect(controller.confidenceFor(controller.fragments.last), 0.55);
      expect(controller.fragmentNeedsReview(controller.fragments.first), isFalse);
      expect(controller.fragmentNeedsReview(controller.fragments.last), isTrue);
      expect(controller.assignedCount, 1);
      expect(controller.reviewCount, 1);
      expect(controller.lastMap, isNotNull);
      expect(controller.lastMap!.latencyMs, 1.1);
      expect(
        controller.note.valueByKey('subjetivo')?.value,
        'Dolor torácico',
      );

      controller.dispose();
    });

    test('reasignar actualiza el documento, confianza y undo/redo', () async {
      final controller = _controller(_FakeBackend());
      await controller.importText('Dolor torácico\nControl en 7 días');
      final second = controller.fragments.last;

      controller.reassign(second.id, 'plan');
      expect(controller.fragments.last.fieldKey, 'plan');
      expect(controller.confidenceFor(controller.fragments.last), 1.0);
      expect(controller.isManual(second.id), isTrue);
      expect(controller.fragmentNeedsReview(controller.fragments.last), isFalse);
      expect(controller.reviewCount, 0);
      expect(controller.note.valueByKey('plan')?.value, 'Control en 7 días');

      controller.reassign(second.id, null);
      expect(controller.fragments.last.fieldKey, isNull);
      expect(controller.note.valueByKey('plan'), isNull);
      expect(controller.fragmentNeedsReview(controller.fragments.last), isTrue);

      expect(controller.undo(), isTrue);
      expect(controller.fragments.last.fieldKey, 'plan');
      expect(controller.note.valueByKey('plan')?.value, 'Control en 7 días');

      expect(controller.redo(), isTrue);
      expect(controller.fragments.last.fieldKey, isNull);

      controller.dispose();
    });

    test('soporta 200 fragmentos con mapeo dentro de presupuesto', () async {
      final backend = _FakeBackend(suggest: false);
      final controller = _controller(backend);
      final text = List.generate(
        200,
        (i) => 'Línea $i con evolución clínica estable',
      ).join('\n');

      final watch = Stopwatch()..start();
      await controller.importText(text);
      watch.stop();

      expect(controller.fragments, hasLength(200));
      expect(controller.reviewCount, 200);
      expect(controller.busy, isFalse);
      expect(watch.elapsedMilliseconds, lessThan(3000));

      final draft = controller.buildDraft(
        title: 'Libreta',
        patientId: 'p1',
        status: NoteStatus.draft,
      );
      expect(draft.fragments, hasLength(200));
      expect(draft.values, isEmpty);

      controller.dispose();
    });

    test('texto vacío no crea fragmentos', () async {
      final controller = _controller(_FakeBackend());
      await controller.importText('   \n\n ');
      expect(controller.fragments, isEmpty);
      expect(controller.error, isNotNull);
      controller.dispose();
    });
  });
}
