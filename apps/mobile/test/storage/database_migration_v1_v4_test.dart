import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/patients/models/patient.dart';
import 'package:mednexo/storage/repositories/drift_note_fragment_repository.dart';
import 'package:mednexo/storage/storage.dart';
import 'package:mednexo/templates/models/note_models.dart';
import 'package:path/path.dart' as p;

const _dek =
    '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

const _templateId = 'tpl_migration';
const _versionId = 'tpl_migration_v1';
const _placeholder = '01950f3a-0000-7000-8000-0000000000ff';

Future<void> _seedTemplate(GeneratedDatabase db, {required String ts}) async {
  await db.customStatement(
    '''
    INSERT INTO templates (id, slug, origin, current_version, created_at, updated_at)
    VALUES (?, ?, 'seed', 1, ?, ?)
    ''',
    [_templateId, 'migracion', ts, ts],
  );
  await db.customStatement(
    '''
    INSERT INTO template_versions
      (id, template_id, version, contract_version, slug, language, title,
       sections_json, fields_json, created_at)
    VALUES (?, ?, 1, 1, 'migracion', 'es', 'Plantilla migrada', ?, ?, ?)
    ''',
    [
      _versionId,
      _templateId,
      jsonEncode([
        {'key': 'subjetivo', 'title': 'Subjetivo', 'order': 1},
      ]),
      jsonEncode([
        {
          'key': 'subjetivo',
          'label': 'Subjetivo',
          'order': 1,
          'type': 'multiline',
        },
        {
          'key': 'plan',
          'label': 'Plan',
          'order': 2,
          'type': 'multiline',
        },
      ]),
      ts,
    ],
  );
}

Future<void> _seedNote(
  GeneratedDatabase db, {
  required String ts,
  String id = 'note-1',
}) async {
  await db.customStatement(
    '''
    INSERT INTO notes
      (id, template_id, template_version, contract_version, title, status,
       created_at, updated_at)
    VALUES (?, ?, 1, 1, 'Nota legacy', 'finalized', ?, ?)
    ''',
    [id, _templateId, ts, ts],
  );
  await db.customStatement(
    '''
    INSERT INTO note_field_values
      (note_id, field_key, field_type, value_json, searchable_text, source)
    VALUES (?, 'subjetivo', 'multiline', ?, 'Dolor torácico', 'manual')
    ''',
    [id, jsonEncode('Dolor torácico')],
  );
  await db.customStatement(
    '''
    INSERT INTO note_field_values
      (note_id, field_key, field_type, value_json, searchable_text, source)
    VALUES (?, 'plan', 'multiline', ?, 'Control en 2 semanas', 'manual')
    ''',
    [id, jsonEncode('Control en 2 semanas')],
  );
}

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('mednexo_migration_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('v1 -> v4 conserva notas, valores y versiones; crea fragments y backup',
      () async {
    final dbFile = File(p.join(tempDir.path, 'v1.db'));
    final ts = DateTime.utc(2026, 12, 1, 10).toIso8601String();

    final dbV1 = await MedNexoDatabase.openFile(
      dbFile,
      dekHex: _dek,
      schemaVersion: 1,
    );
    await _seedTemplate(dbV1, ts: ts);
    await _seedNote(dbV1, ts: ts);
    await dbV1.checkpointWal();
    await dbV1.close();

    final dbV4 = await MedNexoDatabase.openFile(dbFile, dekHex: _dek);
    try {
      expect((await dbV4.inspectCipherSettings())['user_version'], '4');

      final note = await DriftNoteRepository(dbV4).getNoteById('note-1');
      expect(note, isNotNull);
      expect(note!.title, 'Nota legacy');
      expect(note.contractVersion, 2);
      expect(note.patientId, _placeholder);
      expect(note.values, hasLength(2));

      final placeholder = await dbV4.customSelect(
        'SELECT is_placeholder FROM patients WHERE id = ?',
        variables: [Variable<String>(_placeholder)],
      ).getSingle();
      expect(placeholder.read<int>('is_placeholder'), 1);

      final templateVersion = await dbV4.customSelect(
        '''
        SELECT anchors_json, layout_json, source_image_ref
        FROM template_versions WHERE id = ?
        ''',
        variables: [Variable<String>(_versionId)],
      ).getSingle();
      expect(templateVersion.read<String>('anchors_json'), '[]');
      expect(templateVersion.read<String>('layout_json'), '{}');
      expect(templateVersion.readNullable<String>('source_image_ref'), isNull);

      final fragments =
          await DriftNoteFragmentRepository(dbV4).listFragments('note-1');
      expect(fragments, hasLength(2));
      expect(fragments.map((f) => f.fieldKey), containsAll(['subjetivo', 'plan']));
      expect(fragments.map((f) => f.text), containsAll(
        ['Dolor torácico', 'Control en 2 semanas'],
      ));
      expect(fragments.every((f) => f.source.name == 'manual'), isTrue);

      await dbV4.verifyIntegrity();

      // La cascada del FK elimina los fragmentos al borrar la nota.
      await DriftNoteRepository(dbV4).hardDeleteNote('note-1');
      final remaining = await dbV4.customSelect(
        'SELECT COUNT(*) AS c FROM note_fragments WHERE note_id = ?',
        variables: [Variable<String>('note-1')],
      ).getSingle();
      expect(remaining.read<int>('c'), 0);
      await dbV4.verifyIntegrity();
    } finally {
      await dbV4.close();
    }

    final backup = File(
      '${dbFile.path}.pre-migration-v1-to-v4.bak',
    );
    expect(backup.existsSync(), isTrue);
  });

  test('v2 -> v4 conserva el autoguardado y asigna paciente placeholder',
      () async {
    final dbFile = File(p.join(tempDir.path, 'v2.db'));
    final ts = DateTime.utc(2026, 12, 2, 10).toIso8601String();

    final dbV2 = await MedNexoDatabase.openFile(
      dbFile,
      dekHex: _dek,
      schemaVersion: 2,
    );
    await _seedTemplate(dbV2, ts: ts);
    await _seedNote(dbV2, ts: ts);
    await dbV2.customStatement(
      '''
      INSERT INTO note_autosave_draft
        (id, source_note_id, template_id, template_version, contract_version,
         title, status, values_json, updated_at)
      VALUES (1, 'note-1', ?, 1, 1, 'Borrador v2', 'finalized', ?, ?)
      ''',
      [
        _templateId,
        jsonEncode([
          {
            'field_key': 'subjetivo',
            'field_type': 'multiline',
            'value': 'Borrador sin paciente',
            'source': 'manual',
          },
        ]),
        ts,
      ],
    );
    await dbV2.checkpointWal();
    await dbV2.close();

    final dbV4 = await MedNexoDatabase.openFile(dbFile, dekHex: _dek);
    try {
      expect((await dbV4.inspectCipherSettings())['user_version'], '4');

      final note = await DriftNoteRepository(dbV4).getNoteById('note-1');
      expect(note!.patientId, _placeholder);

      final draft = await DriftNoteDraftStore(dbV4).loadDraft();
      expect(draft, isNotNull);
      expect(draft!.patientId, _placeholder);
      expect(draft.title, 'Borrador v2');
      expect(draft.fragments, isNull);
      expect(draft.values.single.value, 'Borrador sin paciente');

      final fragments =
          await DriftNoteFragmentRepository(dbV4).listFragments('note-1');
      expect(fragments, hasLength(2));

      await dbV4.verifyIntegrity();
    } finally {
      await dbV4.close();
    }
  });

  test('una migración fallida restaura la BD original y permite reintentar',
      () async {
    final dbFile = File(p.join(tempDir.path, 'fail.db'));
    final ts = DateTime.utc(2026, 12, 3, 10).toIso8601String();

    final dbV2 = await MedNexoDatabase.openFile(
      dbFile,
      dekHex: _dek,
      schemaVersion: 2,
    );
    await _seedTemplate(dbV2, ts: ts);
    await _seedNote(dbV2, ts: ts);
    await dbV2.checkpointWal();
    await dbV2.close();

    final failingPlan = DatabaseMigrationPlan(
      steps: {
        3: (db) async => throw StateError('fallo simulado en v3'),
        4: DatabaseMigrationPlan.production.steps[4]!,
      },
    );

    await expectLater(
      () => MedNexoDatabase.openFile(
        dbFile,
        dekHex: _dek,
        schemaVersion: 4,
        migrationPlan: failingPlan,
      ),
      throwsA(isA<DatabaseMigrationException>()),
    );

    expect(
      File('${dbFile.path}.pre-migration-v2-to-v4.bak').existsSync(),
      isTrue,
    );

    // La original sigue en v2 y conserva los datos antes de reintentar.
    final dbStillV2 = await MedNexoDatabase.openFile(
      dbFile,
      dekHex: _dek,
      schemaVersion: 2,
    );
    try {
      expect(
        (await dbStillV2.inspectCipherSettings())['user_version'],
        '2',
      );
      final legacy = await dbStillV2.customSelect(
        'SELECT title FROM notes WHERE id = ?',
        variables: [Variable<String>('note-1')],
      ).getSingle();
      expect(legacy.read<String>('title'), 'Nota legacy');
      final values = await dbStillV2.customSelect(
        'SELECT COUNT(*) AS c FROM note_field_values WHERE note_id = ?',
        variables: [Variable<String>('note-1')],
      ).getSingle();
      expect(values.read<int>('c'), 2);
    } finally {
      await dbStillV2.close();
    }

    // Reintento con el plan de producción: migra sin pérdida.
    final dbV4 = await MedNexoDatabase.openFile(dbFile, dekHex: _dek);
    try {
      expect((await dbV4.inspectCipherSettings())['user_version'], '4');
      final note = await DriftNoteRepository(dbV4).getNoteById('note-1');
      expect(note!.patientId, _placeholder);
      final fragments =
          await DriftNoteFragmentRepository(dbV4).listFragments('note-1');
      expect(fragments, hasLength(2));
      await dbV4.verifyIntegrity();
    } finally {
      await dbV4.close();
    }
  });

  test('Note.fromJson acepta contrato v1 sin patient_id', () {
    final note = Note.fromJson({
      'contract_version': 1,
      'id': 'legacy',
      'template_id': _templateId,
      'template_version': 1,
      'title': 'Nota v1',
      'status': 'finalized',
      'created_at': '2026-12-01T10:00:00Z',
      'updated_at': '2026-12-01T10:00:00Z',
      'values': const [],
    });

    expect(note.contractVersion, 1);
    expect(note.patientId, kPlaceholderPatientId);
    expect(note.encounterId, isNull);
  });
}
