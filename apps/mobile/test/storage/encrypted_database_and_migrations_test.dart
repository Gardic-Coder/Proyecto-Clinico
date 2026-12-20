import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/storage/storage.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as raw_sqlite;

const _dekA =
    '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
const _dekB =
    'fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210';

bool _containsUtf8(Uint8List haystack, String needle) {
  final pattern = utf8.encode(needle);
  if (pattern.isEmpty || pattern.length > haystack.length) return false;
  for (var i = 0; i <= haystack.length - pattern.length; i++) {
    var matched = true;
    for (var j = 0; j < pattern.length; j++) {
      if (haystack[i + j] != pattern[j]) {
        matched = false;
        break;
      }
    }
    if (matched) return true;
  }
  return false;
}

Future<void> _seedSampleClinicalData(MedNexoDatabase db) async {
  const tplId = '01950f3a-0000-7000-8000-000000000001';
  const verId = '01950f3a-0000-7000-8000-000000000101';
  const noteId = '01950f3a-0000-7000-8000-000000001001';
  const ts = '2026-01-10T14:00:00.000Z';
  final isV3 = db.schemaVersion >= 3;

  await db.customStatement(
    '''
    INSERT INTO templates (id, slug, origin, current_version, created_at, updated_at)
    VALUES (?, ?, ?, ?, ?, ?)
    ''',
    [tplId, 'soap', 'seed', 1, ts, ts],
  );
  await db.customStatement(
    '''
    INSERT INTO template_versions
      (id, template_id, version, contract_version, slug, language, title, description, sections_json, fields_json, created_at)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ''',
    [
      verId,
      tplId,
      1,
      1,
      'soap',
      'es',
      'Nota SOAP',
      'Formato clínico estructurado',
      jsonEncode([
        {'key': 's', 'title': 'Subjetivo', 'order': 1},
      ]),
      jsonEncode([
        {
          'key': 'motivo_consulta',
          'label': 'Motivo de consulta',
          'order': 1,
          'type': 'text',
          'required': true,
        },
      ]),
      ts,
    ],
  );
  if (isV3) {
    await db.customStatement(
      '''
      INSERT INTO notes
        (id, patient_id, template_id, template_version, contract_version, title, status, created_at, updated_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
      ''',
      [
        noteId,
        '01950f3a-0000-7000-8000-0000000000ff',
        tplId,
        1,
        2,
        'Cama 101 Hipertension Severa',
        'finalized',
        ts,
        ts,
      ],
    );
  } else {
    await db.customStatement(
      '''
      INSERT INTO notes
        (id, template_id, template_version, contract_version, title, status, created_at, updated_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?)
      ''',
      [
        noteId,
        tplId,
        1,
        1,
        'Cama 101 Hipertension Severa',
        'finalized',
        ts,
        ts,
      ],
    );
  }
  await db.customStatement(
    '''
    INSERT INTO note_field_values
      (note_id, field_key, field_type, value_json, searchable_text, source)
    VALUES (?, ?, ?, ?, ?, ?)
    ''',
    [
      noteId,
      'motivo_consulta',
      'text',
      jsonEncode('Cefalea occipital refractaria 180mmHg'),
      'Cefalea occipital refractaria 180mmHg',
      'manual',
    ],
  );
  await db.customStatement(
    'INSERT INTO notes_fts (note_id, title, body) VALUES (?, ?, ?)',
    [
      noteId,
      'Cama 101 Hipertension Severa',
      'Cefalea occipital refractaria 180mmHg',
    ],
  );
  await db.customStatement(
    '''
    INSERT INTO user_calculators
      (id, contract_version, version, title, category, definition_json, created_at, updated_at)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
    ''',
    [
      'calc_personal_pam',
      1,
      1,
      'Presión Arterial Media',
      'cardiovascular',
      '{"id":"calc_personal_pam","title":"Presión Arterial Media"}',
      ts,
      ts,
    ],
  );
}

void main() {
  late Directory tempDir;

  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('mednexo_storage15a_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('abre en modo SQLCipher v4, cifra .db y -wal (incluyendo FTS5) y verifica integridad',
      () async {
    final dbFile = File(p.join(tempDir.path, 'mednexo_clinical.db'));
    final db = await MedNexoDatabase.openFile(dbFile, dekHex: _dekA);

    final settings = await db.inspectCipherSettings();
    expect(settings['cipher'], 'sqlcipher');
    expect(settings['legacy'], '4');
    expect(settings['foreign_keys'], '1');
    expect(settings['user_version'], '$kCurrentDbSchemaVersion');
    expect(settings['journal_mode'], 'wal');

    await _seedSampleClinicalData(db);
    await db.verifyIntegrity();

    // Búsqueda FTS5 sin tildes dentro de la BD cifrada.
    final hits = await db.customSelect(
      'SELECT note_id FROM notes_fts WHERE notes_fts MATCH ?',
      variables: [const Variable<String>('refractaria')],
    ).get();
    expect(hits, hasLength(1));
    expect(hits.first.read<String>('note_id'), '01950f3a-0000-7000-8000-000000001001');

    // Inspecciona archivo WAL antes de checkpoint/cierre si existe en disco.
    final walFile = File('${dbFile.path}-wal');
    if (await walFile.exists()) {
      final walBytes = await walFile.readAsBytes();
      expect(_containsUtf8(walBytes, 'Cefalea occipital'), isFalse);
      expect(_containsUtf8(walBytes, 'refractaria'), isFalse);
      expect(_containsUtf8(walBytes, 'Hipertension'), isFalse);
      expect(_containsUtf8(walBytes, 'Presión Arterial'), isFalse);
    }

    await db.checkpointWal();
    await db.close();

    // Inspecciona bytes crudos del archivo .db en disco.
    final rawBytes = await dbFile.readAsBytes();
    expect(rawBytes.length, greaterThan(4096));
    expect(_containsUtf8(rawBytes, 'SQLite format 3'), isFalse);
    expect(_containsUtf8(rawBytes, 'Cefalea occipital'), isFalse);
    expect(_containsUtf8(rawBytes, 'refractaria'), isFalse);
    expect(_containsUtf8(rawBytes, 'Hipertension'), isFalse);
    expect(_containsUtf8(rawBytes, 'Nota SOAP'), isFalse);
    expect(_containsUtf8(rawBytes, 'calc_personal_pam'), isFalse);
  });

  test('rechaza clave inválida o ausente sin alterar el archivo y sobrevive a reinicios',
      () async {
    final dbFile = File(p.join(tempDir.path, 'locked_clinical.db'));
    final writer = await MedNexoDatabase.openFile(dbFile, dekHex: _dekA);
    await _seedSampleClinicalData(writer);
    await writer.checkpointWal();
    await writer.close();

    final originalSize = await dbFile.length();

    // 1. Formato de DEK inválido rechazado antes de abrir.
    await expectLater(
      () => MedNexoDatabase.openFile(dbFile, dekHex: 'corto'),
      throwsA(
        isA<DatabaseDecryptionException>().having(
          (e) => e.reason,
          'reason',
          DecryptionFailureReason.corruptedKey,
        ),
      ),
    );

    // 2. Lectura cruda sin clave debe fallar.
    final rawUnkeyed = raw_sqlite.sqlite3.open(dbFile.path);
    try {
      expect(
        () => rawUnkeyed.select('SELECT count(*) FROM sqlite_master;'),
        throwsA(isA<raw_sqlite.SqliteException>()),
      );
    } finally {
      rawUnkeyed.close();
    }

    // 3. Apertura con DEK errónea lanza DatabaseDecryptionException y NO borra ni altera el archivo.
    await expectLater(
      () => MedNexoDatabase.openFile(dbFile, dekHex: _dekB),
      throwsA(
        isA<DatabaseDecryptionException>().having(
          (e) => e.reason,
          'reason',
          DecryptionFailureReason.invalidKeyOrCorruptedFile,
        ),
      ),
    );
    expect(await dbFile.exists(), isTrue);
    expect(await dbFile.length(), originalSize);

    // 4. Reapertura con la DEK correcta recupera todos los datos íntegros.
    final reader = await MedNexoDatabase.openFile(dbFile, dekHex: _dekA);
    try {
      final row = await reader.customSelect(
        'SELECT title, status FROM notes WHERE id = ?',
        variables: [
          const Variable<String>('01950f3a-0000-7000-8000-000000001001'),
        ],
      ).getSingle();
      expect(row.read<String>('title'), 'Cama 101 Hipertension Severa');
      expect(row.read<String>('status'), 'finalized');
    } finally {
      await reader.close();
    }
  });

  test('aplica claves foráneas estrictas sobre template_versions y notes',
      () async {
    final dbFile = File(p.join(tempDir.path, 'fk_check.db'));
    final db = await MedNexoDatabase.openFile(dbFile, dekHex: _dekA);
    try {
      // Insertar nota referenciando una template_version inexistente debe fallar.
      await expectLater(
        () => db.customStatement(
          '''
          INSERT INTO notes
            (id, patient_id, template_id, template_version, contract_version, title, status, created_at, updated_at)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
          ''',
          [
            UuidV7.generate(),
            '01950f3a-0000-7000-8000-0000000000ff',
            '01950f3a-0000-7000-8000-999999999999',
            1,
            2,
            'Nota huérfana',
            'draft',
            '2026-01-10T14:00:00Z',
            '2026-01-10T14:00:00Z',
          ],
        ),
        throwsA(anything),
      );

      // Una template_version referenciada por una nota no puede borrarse (ON DELETE RESTRICT).
      await _seedSampleClinicalData(db);
      await expectLater(
        () => db.customStatement(
          'DELETE FROM template_versions WHERE template_id = ? AND version = ?',
          ['01950f3a-0000-7000-8000-000000000001', 1],
        ),
        throwsA(anything),
      );
    } finally {
      await db.close();
    }
  });

  test('migraciones transaccionales forward-only v1 -> v2 -> v3 preservan datos cifrados',
      () async {
    final dbFile = File(p.join(tempDir.path, 'migrated_clinical.db'));

    final v1 = await MedNexoDatabase.openFile(
      dbFile,
      dekHex: _dekA,
      schemaVersion: 1,
    );
    await _seedSampleClinicalData(v1);
    await v1.checkpointWal();
    await v1.close();

    final planV3 = DatabaseMigrationPlan(
      steps: {
        2: (db) async {
          await db.customStatement(
            "ALTER TABLE notes ADD COLUMN pinned INTEGER NOT NULL DEFAULT 0",
          );
        },
        3: (db) async {
          await db.customStatement(
            'ALTER TABLE notes ADD COLUMN patient_local_id TEXT',
          );
        },
      },
    );

    final v3 = await MedNexoDatabase.openFile(
      dbFile,
      dekHex: _dekA,
      schemaVersion: 3,
      migrationPlan: planV3,
    );
    try {
      final settings = await v3.inspectCipherSettings();
      expect(settings['user_version'], '3');
      expect(settings['cipher'], 'sqlcipher');

      final row = await v3.customSelect(
        'SELECT title, pinned, patient_local_id FROM notes WHERE id = ?',
        variables: [
          const Variable<String>('01950f3a-0000-7000-8000-000000001001'),
        ],
      ).getSingle();
      expect(row.read<String>('title'), 'Cama 101 Hipertension Severa');
      expect(row.read<int>('pinned'), 0);
      expect(row.readNullable<String>('patient_local_id'), isNull);

      await v3.verifyIntegrity();
      await v3.checkpointWal();
    } finally {
      await v3.close();
    }

    // Tras migrar a v3, el archivo en disco continúa completamente cifrado.
    final rawBytes = await dbFile.readAsBytes();
    expect(_containsUtf8(rawBytes, 'SQLite format 3'), isFalse);
    expect(_containsUtf8(rawBytes, 'Cefalea occipital'), isFalse);
  });

  test('hace rollback atómico si una migración falla y conserva user_version intacta',
      () async {
    final dbFile = File(p.join(tempDir.path, 'rollback_clinical.db'));

    final v1 = await MedNexoDatabase.openFile(
      dbFile,
      dekHex: _dekA,
      schemaVersion: 1,
    );
    await _seedSampleClinicalData(v1);
    await v1.checkpointWal();
    await v1.close();

    final brokenPlan = DatabaseMigrationPlan(
      steps: {
        2: (db) async {
          await db.customStatement(
            'ALTER TABLE notes ADD COLUMN temp_col TEXT',
          );
          await db.customStatement('SELECT * FROM tabla_inexistente_boom;');
        },
      },
    );

    await expectLater(
      () => MedNexoDatabase.openFile(
        dbFile,
        dekHex: _dekA,
        schemaVersion: 2,
        migrationPlan: brokenPlan,
      ),
      throwsA(
        isA<DatabaseMigrationException>()
            .having((e) => e.fromVersion, 'fromVersion', 1)
            .having((e) => e.toVersion, 'toVersion', 2),
      ),
    );

    // Reabrir en v1 demuestra que user_version sigue en 1 y temp_col se revirtió.
    final recovered = await MedNexoDatabase.openFile(
      dbFile,
      dekHex: _dekA,
      schemaVersion: 1,
    );
    try {
      final settings = await recovered.inspectCipherSettings();
      expect(settings['user_version'], '1');

      final columns = await recovered
          .customSelect('PRAGMA table_info(notes);')
          .get();
      final colNames = columns.map((r) => r.read<String>('name')).toSet();
      expect(colNames.contains('temp_col'), isFalse);

      final countRow =
          await recovered.customSelect('SELECT count(*) AS c FROM notes;').getSingle();
      expect(countRow.read<int>('c'), 1);
    } finally {
      await recovered.close();
    }
  });

  test('migra v3 -> v4 y backfillea fragmentos desde note_field_values',
      () async {
    final dbFile = File(p.join(tempDir.path, 'v3_to_v4.db'));
    final v3 = await MedNexoDatabase.openFile(
      dbFile,
      dekHex: _dekA,
      schemaVersion: 3,
    );
    await _seedSampleClinicalData(v3);
    await v3.checkpointWal();
    await v3.close();

    final v4 = await MedNexoDatabase.openFile(dbFile, dekHex: _dekA);
    try {
      final settings = await v4.inspectCipherSettings();
      expect(settings['user_version'], '4');

      final rows = await v4.customSelect(
        'SELECT * FROM note_fragments WHERE note_id = ?',
        variables: const [
          Variable<String>('01950f3a-0000-7000-8000-000000001001'),
        ],
      ).get();
      expect(rows, hasLength(1));
      final row = rows.single;
      expect(row.read<String>('field_key'), 'motivo_consulta');
      expect(row.read<String>('source'), 'manual');
      expect(
        row.read<String>('text'),
        'Cefalea occipital refractaria 180mmHg',
      );
      expect(row.read<int>('order_index'), 0);
      expect(row.read<int>('revision'), 0);

      final columns = await v4
          .customSelect('PRAGMA table_info(note_autosave_draft);')
          .get();
      expect(
        columns.map((r) => r.read<String>('name')),
        contains('fragments_json'),
      );
    } finally {
      await v4.close();
    }
  });
}
