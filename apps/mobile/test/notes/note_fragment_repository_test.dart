import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/geometry/normalized_bbox.dart';
import 'package:mednexo/patients/models/patient.dart';
import 'package:mednexo/storage/mednexo_database.dart';
import 'package:mednexo/storage/repositories/drift_note_fragment_repository.dart';
import 'package:mednexo/storage/repositories/drift_note_repository.dart';
import 'package:mednexo/storage/repositories/drift_template_store.dart';
import 'package:mednexo/templates/models/field_definition.dart';
import 'package:mednexo/templates/models/field_type.dart';
import 'package:mednexo/templates/models/note_fragment.dart';
import 'package:mednexo/templates/models/note_models.dart';
import 'package:mednexo/templates/models/template_models.dart';
import 'package:path/path.dart' as p;

const _dek =
    '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

void main() {
  late Directory tempDir;
  late MedNexoDatabase db;
  late DriftNoteRepository notes;
  late DriftNoteFragmentRepository fragments;

  final now = DateTime.utc(2026, 12, 5, 10);

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('mednexo_fragments_');
    db = await MedNexoDatabase.openFile(
      File(p.join(tempDir.path, 'fragments.db')),
      dekHex: _dek,
    );
    notes = DriftNoteRepository(db);
    fragments = DriftNoteFragmentRepository(db);

    await DriftTemplateStore(db).saveUserTemplate(
      Template(
        id: 'tpl-1',
        origin: TemplateOrigin.user,
        currentVersion: 1,
        createdAt: now,
        updatedAt: now,
        versions: [
          TemplateVersion(
            id: 'ver-1',
            templateId: 'tpl-1',
            version: 1,
            title: 'Nota',
            createdAt: now,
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
          ),
        ],
      ),
    );
    await notes.saveNote(
      Note(
        id: 'n1',
        patientId: kPlaceholderPatientId,
        templateId: 'tpl-1',
        templateVersion: 1,
        title: 'Nota de prueba',
        status: NoteStatus.draft,
        values: const [],
        createdAt: now,
        updatedAt: now,
      ),
    );
  });

  tearDown(() async {
    await db.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  NoteFragment fragment(
    String id, {
    String text = 'texto',
    String? fieldKey,
    int order = 0,
    NoteFragmentSource source = NoteFragmentSource.manual,
    NormalizedBBox? bbox,
  }) =>
      NoteFragment(
        id: id,
        noteId: 'n1',
        text: text,
        source: source,
        fieldKey: fieldKey,
        bbox: bbox,
        orderIndex: order,
        createdAt: now,
        updatedAt: now,
      );

  test('CRUD, orden, asignación y revisión', () async {
    await fragments.saveFragment(fragment('f1', text: 'A', order: 0));
    await fragments.saveFragment(fragment('f2', text: 'B', order: 1));

    var list = await fragments.listFragments('n1');
    expect(list.map((f) => f.id), ['f1', 'f2']);

    expect(await fragments.assignToField('f1', 'subjetivo'), isTrue);
    list = await fragments.listFragments('n1');
    expect(list.first.fieldKey, 'subjetivo');
    expect(list.first.revision, 1);

    await fragments.reorder('n1', ['f2', 'f1']);
    list = await fragments.listFragments('n1');
    expect(list.map((f) => f.id), ['f2', 'f1']);
    expect(list.first.orderIndex, 0);
    expect(list.last.orderIndex, 1);

    expect(await fragments.clearField('f1'), isTrue);
    expect((await fragments.getFragmentById('f1'))!.fieldKey, isNull);
  });

  test('replace y guardado atómico nota+fragmentos', () async {
    await fragments.replaceFragments('n1', [
      fragment('f1', text: 'Uno', order: 0),
      fragment('f2', text: 'Dos', order: 1),
    ]);
    expect(await fragments.countFragments('n1'), 2);

    final note = (await notes.getNoteById('n1'))!;
    await notes.saveNoteWithFragments(note, [
      fragment('f3', text: 'Tres', order: 0),
    ]);
    final withFragments = await notes.getNoteWithFragments('n1');
    expect(withFragments, isNotNull);
    expect(withFragments!.fragments.map((f) => f.id), ['f3']);
  });

  test('merge y split actualizan contenido y orden', () async {
    await fragments.saveFragment(fragment('f1', text: 'Uno', order: 0));
    await fragments.saveFragment(fragment('f2', text: 'Dos', order: 1));

    final merged = fragment(
      'f3',
      text: 'Uno\nDos',
      order: 0,
      bbox: const NormalizedBBox(x: 0.1, y: 0.1, w: 0.2, h: 0.2),
    );
    await fragments.merge('n1', ['f1', 'f2'], merged);
    expect(await fragments.countFragments('n1'), 1);
    expect(
      (await fragments.getFragmentById('f1', includeDeleted: true))!.isDeleted,
      isTrue,
    );

    final second = fragment('f4', text: 'Dos', order: 1);
    await fragments.split('n1', 'f3', 'Uno', 3, second);
    final list = await fragments.listFragments('n1');
    expect(list.map((f) => f.id), ['f3', 'f4']);
    expect(list.first.text, 'Uno');
  });

  test('soft delete/restore y cascada al borrar la nota', () async {
    await fragments.saveFragment(fragment('f1'));
    expect(await fragments.softDeleteFragment('f1'), isTrue);
    expect(await fragments.listFragments('n1'), isEmpty);
    expect(await fragments.restoreFragment('f1'), isTrue);
    expect(await fragments.listFragments('n1'), hasLength(1));

    await notes.hardDeleteNote('n1');
    expect(await fragments.countFragments('n1', includeDeleted: true), 0);
  });

  test('rechaza fragmentos inválidos', () async {
    await expectLater(
      () => fragments.saveFragment(fragment('f1', text: '')),
      throwsArgumentError,
    );
    await expectLater(
      () => fragments.saveFragment(
        fragment('f1', bbox: const NormalizedBBox(x: 0.9, y: 0, w: 0.2, h: 0.1)),
      ),
      throwsArgumentError,
    );
  });
}
