import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/patients/models/patient.dart';
import 'package:mednexo/storage/mednexo_database.dart';
import 'package:mednexo/storage/repositories/drift_note_draft_store.dart';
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
  late DriftNoteDraftStore drafts;
  late DriftNoteFragmentRepository fragments;

  final now = DateTime.utc(2026, 12, 5, 10);

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('mednexo_frag_draft_');
    db = await MedNexoDatabase.openFile(
      File(p.join(tempDir.path, 'draft.db')),
      dekHex: _dek,
    );
    notes = DriftNoteRepository(db);
    drafts = DriftNoteDraftStore(db);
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
        title: 'Nota',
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

  NoteFragment fragment(String id, String text) => NoteFragment(
        id: id,
        noteId: 'n1',
        text: text,
        fieldKey: 'subjetivo',
        orderIndex: 0,
        createdAt: now,
        updatedAt: now,
      );

  NoteAutosaveDraft draft({
    List<NoteFragment>? fragments,
  }) =>
      NoteAutosaveDraft(
        sourceNoteId: 'n1',
        patientId: kPlaceholderPatientId,
        templateId: 'tpl-1',
        templateVersion: 1,
        title: 'Nota',
        status: NoteStatus.draft,
        values: const [],
        fragments: fragments,
        updatedAt: now,
      );

  test('autosave persiste y preserva fragmentos cuando el llamador no los pasa',
      () async {
    await drafts.saveDraft(draft(fragments: [fragment('f1', 'Uno')]));
    expect((await drafts.loadDraft())!.fragments, hasLength(1));

    // El editor actual no gestiona fragmentos: null debe preservar.
    await drafts.saveDraft(draft(fragments: null));
    expect((await drafts.loadDraft())!.fragments, hasLength(1));

    await drafts.saveDraft(draft(fragments: [fragment('f2', 'Dos')]));
    final loaded = await drafts.loadDraft();
    expect(loaded!.fragments, hasLength(1));
    expect(loaded.fragments!.single.id, 'f2');
  });

  test('commitNoteAndClearDraft mueve fragmentos a la nota', () async {
    await drafts.saveDraft(draft(fragments: [fragment('f1', 'Uno')]));
    final note = (await notes.getNoteById('n1'))!;
    await drafts.commitNoteAndClearDraft(note, notes);

    expect(await drafts.hasDraft(), isFalse);
    expect(await fragments.countFragments('n1'), 1);
    expect((await fragments.listFragments('n1')).single.text, 'Uno');
  });
}
