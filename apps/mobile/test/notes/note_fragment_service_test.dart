import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/notes/services/note_fragment_service.dart';
import 'package:mednexo/templates/models/field_definition.dart';
import 'package:mednexo/templates/models/field_type.dart';
import 'package:mednexo/templates/models/note_fragment.dart';
import 'package:mednexo/templates/models/note_models.dart';
import 'package:mednexo/templates/models/template_models.dart';

final _now = DateTime.utc(2026, 12, 5, 10);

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
        FieldDefinition(
          key: 'ta',
          label: 'TA',
          order: 3,
          type: FieldType.number,
          validation: FieldValidation(min: 40, max: 300),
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
      values: const [
        NoteFieldValue(
          fieldKey: 'subjetivo',
          fieldType: FieldType.multiline,
          value: 'Dolor torácico',
        ),
        NoteFieldValue(
          fieldKey: 'plan',
          fieldType: FieldType.multiline,
          value: 'Control',
        ),
        NoteFieldValue(
          fieldKey: 'ta',
          fieldType: FieldType.number,
          value: 140,
        ),
      ],
      createdAt: _now,
      updatedAt: _now,
    );

NoteFragment _fragment(
  String id,
  String text, {
  String? fieldKey,
  int order = 0,
  NoteFragmentSource source = NoteFragmentSource.manual,
}) =>
    NoteFragment(
      id: id,
      noteId: 'n1',
      text: text,
      fieldKey: fieldKey,
      orderIndex: order,
      source: source,
      confidence: 1,
      createdAt: _now,
      updatedAt: _now,
    );

NoteFragmentService _service({List<NoteFragment>? fragments}) =>
    NoteFragmentService(
      note: _note(),
      version: _version(),
      fragments: fragments ??
          [
            _fragment('f1', 'Dolor torácico', fieldKey: 'subjetivo', order: 0),
            _fragment(
              'f2',
              'Sudoración',
              fieldKey: 'subjetivo',
              order: 1,
              source: NoteFragmentSource.ocr,
            ),
            _fragment(
              'f3',
              '145',
              fieldKey: 'ta',
              order: 2,
              source: NoteFragmentSource.ocr,
            ),
          ],
    );

void main() {
  group('NoteFragmentService', () {
    test('reconstruye text/multiline y parsea campos tipados válidos', () {
      final service = _service();
      expect(
        service.note.valueByKey('subjetivo')!.value,
        'Dolor torácico\nSudoración',
      );
      expect(service.note.valueByKey('plan')!.value, 'Control');
      expect(service.note.valueByKey('ta')!.value, 145);
      expect(service.needsReview, isEmpty);
    });

    test('reasignar no duplica y undo/redo restauran el estado', () {
      final service = _service();
      service.assignToField('f2', 'plan');

      expect(service.note.valueByKey('subjetivo')!.value, 'Dolor torácico');
      expect(service.note.valueByKey('plan')!.value, 'Sudoración\nControl');

      expect(service.undo(), isTrue);
      expect(
        service.note.valueByKey('subjetivo')!.value,
        'Dolor torácico\nSudoración',
      );
      expect(service.note.valueByKey('plan')!.value, 'Control');

      expect(service.redo(), isTrue);
      expect(service.note.valueByKey('subjetivo')!.value, 'Dolor torácico');
    });

    test('editar texto actualiza el campo y se puede deshacer', () {
      final service = _service();
      service.editText('f2', 'Sudoración nocturna');
      expect(
        service.note.valueByKey('subjetivo')!.value,
        'Dolor torácico\nSudoración nocturna',
      );
      service.undo();
      expect(
        service.note.valueByKey('subjetivo')!.value,
        'Dolor torácico\nSudoración',
      );
    });

    test('reordenar cambia el orden de concatenación', () {
      final service = _service();
      final planId =
          service.fragments.firstWhere((f) => f.fieldKey == 'plan').id;
      service.reorder(['f2', 'f3', 'f1', planId]);
      expect(
        service.note.valueByKey('subjetivo')!.value,
        'Sudoración\nDolor torácico',
      );
    });

    test('merge y split mantienen el texto y el orden', () {
      final service = _service();
      service.merge(['f1', 'f2']);
      expect(service.fragments, hasLength(3));
      expect(
        service.fragments
            .firstWhere((f) => f.fieldKey == 'subjetivo')
            .text,
        'Dolor torácico\nSudoración',
      );

      final mergedId = service.fragments
          .firstWhere((f) => f.fieldKey == 'subjetivo')
          .id;
      service.split(mergedId, 14);
      expect(
        service.fragments.where((f) => f.fieldKey == 'subjetivo'),
        hasLength(2),
      );
    });

    test('campo tipado inválido queda en needsReview sin sobrescribir', () {
      final service = _service(
        fragments: [
          _fragment(
            'f1',
            'TA: 145/90',
            fieldKey: 'ta',
            source: NoteFragmentSource.ocr,
          ),
        ],
      );
      expect(service.note.valueByKey('ta')!.value, 140);
      expect(service.needsReview, contains('ta'));
    });

    test('splitPastedText separa párrafos, líneas y frases largas', () {
      final chunks = NoteFragmentService.splitPastedText(
        'Motivo: cefalea\n\nTA 140/90\nControl en 30 días. '
        '${'Texto muy largo sin puntuación ' * 20}',
      );
      expect(chunks, contains('Motivo: cefalea'));
      expect(chunks, contains('TA 140/90'));
      expect(chunks.length, greaterThanOrEqualTo(3));
      expect(chunks.every((c) => c.trim().isNotEmpty), isTrue);
    });

    test('addTextFragments añade en orden y applyFieldAssignments es atómico',
        () {
      final service = NoteFragmentService(
        note: Note(
          id: 'n1',
          patientId: 'p1',
          templateId: 'tpl-1',
          templateVersion: 1,
          title: 'Nota',
          status: NoteStatus.draft,
          values: const [],
          createdAt: _now,
          updatedAt: _now,
        ),
        version: _version(),
        fragments: const [],
      );

      final added = service.addTextFragments('Dolor torácico\nControl en 7 días');
      expect(added.map((f) => f.orderIndex), [0, 1]);
      expect(service.fragments, hasLength(2));
      expect(service.note.values, isEmpty);

      service.applyFieldAssignments({
        added[0].id: 'subjetivo',
        added[1].id: 'plan',
      });
      expect(service.fragments.first.fieldKey, 'subjetivo');
      expect(service.fragments.last.fieldKey, 'plan');
      expect(service.note.valueByKey('subjetivo')!.value, 'Dolor torácico');
      expect(service.note.valueByKey('plan')!.value, 'Control en 7 días');

      expect(service.undo(), isTrue);
      expect(service.fragments.any((f) => f.fieldKey == 'subjetivo'), isFalse);
      expect(service.redo(), isTrue);
      expect(service.fragments.first.fieldKey, 'subjetivo');
    });
  });
}
