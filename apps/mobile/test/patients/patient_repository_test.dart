import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/patients/models/encounter.dart';
import 'package:mednexo/patients/models/patient.dart';
import 'package:mednexo/storage/mednexo_database.dart';
import 'package:mednexo/storage/repositories/drift_encounter_repository.dart';
import 'package:mednexo/storage/repositories/drift_note_draft_store.dart';
import 'package:mednexo/storage/repositories/drift_note_repository.dart';
import 'package:mednexo/storage/repositories/drift_patient_repository.dart';
import 'package:mednexo/storage/repositories/drift_template_store.dart';
import 'package:mednexo/templates/models/field_definition.dart';
import 'package:mednexo/templates/models/field_type.dart';
import 'package:mednexo/templates/models/note_models.dart';
import 'package:mednexo/templates/models/template_models.dart';
import 'package:path/path.dart' as p;

const _dek =
    '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

void main() {
  late Directory tempDir;
  late MedNexoDatabase db;
  late DriftPatientRepository patients;
  late DriftEncounterRepository encounters;
  late DriftNoteRepository notes;

  final now = DateTime.utc(2026, 12, 5, 10);

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('mednexo_patients_');
    db = await MedNexoDatabase.openFile(
      File(p.join(tempDir.path, 'patients.db')),
      dekHex: _dek,
    );
    patients = DriftPatientRepository(db);
    encounters = DriftEncounterRepository(db);
    notes = DriftNoteRepository(db);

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
                key: 'motivo',
                label: 'Motivo',
                order: 1,
                type: FieldType.text,
              ),
            ],
          ),
        ],
      ),
    );
  });

  tearDown(() async {
    await db.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('el paciente placeholder existe y queda oculto por defecto', () async {
    final placeholder = await patients.getPatientById(kPlaceholderPatientId);
    expect(placeholder, isNotNull);
    expect(placeholder!.isPlaceholder, isTrue);

    final visible = await patients.listPatients(includePlaceholder: false);
    expect(visible, isEmpty);
  });

  test('CRUD, búsqueda local y aislamiento por paciente', () async {
    final p1 = Patient(
      id: 'p1',
      displayName: 'Ana Pérez',
      documentNumber: 'V-12345678',
      createdAt: now,
      updatedAt: now,
    );
    final p2 = Patient(
      id: 'p2',
      displayName: 'Luis Gómez',
      documentNumber: 'V-87654321',
      createdAt: now,
      updatedAt: now,
    );
    await patients.savePatient(p1);
    await patients.savePatient(p2);

    expect(await patients.searchPatients('Ana'), hasLength(1));
    expect(await patients.searchPatients('12345678'), hasLength(1));
    expect(await patients.getPatientById('p1'), p1);

    final e1 = Encounter(
      id: 'e1',
      patientId: 'p1',
      occurredAt: now,
      type: EncounterType.outpatient,
      createdAt: now,
      updatedAt: now,
    );
    await encounters.saveEncounter(e1);
    expect(await encounters.listEncountersByPatient('p1'), hasLength(1));

    await notes.saveNote(
      Note(
        id: 'n1',
        patientId: 'p1',
        encounterId: 'e1',
        templateId: 'tpl-1',
        templateVersion: 1,
        title: 'Nota de Ana',
        status: NoteStatus.draft,
        values: const [],
        createdAt: now,
        updatedAt: now,
      ),
    );
    await notes.saveNote(
      Note(
        id: 'n2',
        patientId: 'p2',
        templateId: 'tpl-1',
        templateVersion: 1,
        title: 'Nota de Luis',
        status: NoteStatus.draft,
        values: const [],
        createdAt: now,
        updatedAt: now,
      ),
    );

    final p1Notes = await notes.listNotesByPatient('p1');
    expect(p1Notes, hasLength(1));
    expect(p1Notes.single.id, 'n1');
  });

  test('soft-delete, restore y purga eliminan contenido clínico', () async {
    final p1 = Patient(
      id: 'p1',
      displayName: 'Ana Pérez',
      createdAt: now,
      updatedAt: now,
    );
    await patients.savePatient(p1);
    await encounters.saveEncounter(
      Encounter(
        id: 'e1',
        patientId: 'p1',
        occurredAt: now,
        type: EncounterType.inpatient,
        createdAt: now,
        updatedAt: now,
      ),
    );
    await notes.saveNote(
      Note(
        id: 'n1',
        patientId: 'p1',
        templateId: 'tpl-1',
        templateVersion: 1,
        title: 'Nota',
        status: NoteStatus.finalized,
        values: const [],
        createdAt: now,
        updatedAt: now,
      ),
    );

    final draftStore = DriftNoteDraftStore(db);
    await draftStore.saveDraft(
      NoteAutosaveDraft(
        patientId: 'p1',
        templateId: 'tpl-1',
        templateVersion: 1,
        title: 'Borrador de Ana',
        status: NoteStatus.draft,
        values: const [],
        updatedAt: now,
      ),
    );

    expect(await patients.softDeletePatient('p1'), isTrue);
    expect(await patients.getPatientById('p1'), isNull);
    expect(await patients.searchPatients('Ana'), isEmpty);

    expect(await patients.restorePatient('p1'), isTrue);
    expect(await patients.getPatientById('p1'), isNotNull);

    expect(await patients.purgePatient('p1'), isTrue);
    expect(await patients.getPatientById('p1', includeDeleted: true), isNull);
    expect(await notes.getNoteById('n1', includeDeleted: true), isNull);
    expect(await encounters.listEncountersByPatient('p1'), isEmpty);
    expect(await draftStore.hasDraft(), isFalse);
  });
}
