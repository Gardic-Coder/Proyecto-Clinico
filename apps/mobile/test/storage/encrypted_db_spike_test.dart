import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as raw_sqlite;

/// Clave DEK sintética de 256 bits (64 caracteres hex) exclusiva para tests.
const _testDekHex =
    '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
const _wrongDekHex =
    'fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210';

void _applySqlCipherV4Key(raw_sqlite.Database db, String dekHex) {
  db.execute("PRAGMA cipher = 'sqlcipher';");
  db.execute('PRAGMA legacy = 4;');
  db.execute("PRAGMA key = \"x'$dekHex'\";");
}

/// Base de datos Drift mínima para el spike #8 (sin requerir generación .g.dart).
class _SpikeEncryptedDb extends GeneratedDatabase {
  _SpikeEncryptedDb(
    File file, {
    required String dekHex,
    required this.targetVersion,
  }) : super(
          NativeDatabase(
            file,
            setup: (rawDb) {
              _applySqlCipherV4Key(rawDb, dekHex);
            },
          ),
        );

  final int targetVersion;

  @override
  int get schemaVersion => targetVersion;

  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await customStatement('''
            CREATE TABLE notes (
              id TEXT PRIMARY KEY NOT NULL,
              title TEXT NOT NULL,
              body TEXT NOT NULL
            )
          ''');
          await customStatement('''
            CREATE VIRTUAL TABLE notes_fts USING fts5(
              note_id UNINDEXED,
              title,
              body
            )
          ''');
        },
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            await customStatement(
              "ALTER TABLE notes ADD COLUMN status TEXT NOT NULL DEFAULT 'draft'",
            );
          }
        },
      );
}

bool _containsUtf8(Uint8List haystack, String needle) {
  final pattern = utf8.encode(needle);
  if (pattern.isEmpty || pattern.length > haystack.length) return false;
  for (var i = 0; i <= haystack.length - pattern.length; i++) {
    var match = true;
    for (var j = 0; j < pattern.length; j++) {
      if (haystack[i + j] != pattern[j]) {
        match = false;
        break;
      }
    }
    if (match) return true;
  }
  return false;
}

void main() {
  late Directory tempDir;

  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('mednexo_spike8_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('sqlite3mc activa cipher sqlcipher v4 y cifra datos + FTS5 en disco',
      () async {
    final dbFile = File(p.join(tempDir.path, 'clinical.db'));
    final db = _SpikeEncryptedDb(dbFile, dekHex: _testDekHex, targetVersion: 1);

    // Verifica que el build hook enlazó SQLite3MultipleCiphers en modo sqlcipher v4.
    final cipherRow = await db.customSelect('PRAGMA cipher;').getSingle();
    final cipherValue = '${cipherRow.data.values.first}'.toLowerCase();
    expect(cipherValue, 'sqlcipher');
    final legacyRow = await db.customSelect('PRAGMA legacy;').getSingle();
    expect('${legacyRow.data.values.first}', '4');

    await db.customStatement(
      'INSERT INTO notes (id, title, body) VALUES (?, ?, ?)',
      [
        'n1',
        'Demo Cama 101',
        'Cefalea occipital sintetica 145mmHg hipertension',
      ],
    );
    await db.customStatement(
      'INSERT INTO notes_fts (note_id, title, body) VALUES (?, ?, ?)',
      [
        'n1',
        'Demo Cama 101',
        'Cefalea occipital sintetica 145mmHg hipertension',
      ],
    );
    await db.customStatement(
      'INSERT INTO notes_fts (note_id, title, body) VALUES (?, ?, ?)',
      [
        'n2',
        'Demo Sala B',
        'Evolucion afebril estable sin signos de alarma',
      ],
    );

    // Búsqueda FTS5 dentro de la BD cifrada.
    final hits = await db.customSelect(
      'SELECT note_id, title FROM notes_fts WHERE notes_fts MATCH ?',
      variables: [const Variable<String>('hipertension')],
    ).get();
    expect(hits, hasLength(1));
    expect(hits.first.read<String>('note_id'), 'n1');

    await db.close();

    // Verificación de bytes crudos en disco: ni cabecera SQLite ni texto clínico.
    final rawBytes = await dbFile.readAsBytes();
    expect(rawBytes.length, greaterThan(4096));
    expect(_containsUtf8(rawBytes, 'SQLite format 3'), isFalse);
    expect(_containsUtf8(rawBytes, 'Cefalea occipital'), isFalse);
    expect(_containsUtf8(rawBytes, 'hipertension'), isFalse);
    expect(_containsUtf8(rawBytes, 'afebril'), isFalse);
  });

  test('rechaza apertura sin clave o con clave incorrecta y reabre con DEK válida',
      () async {
    final dbFile = File(p.join(tempDir.path, 'locked.db'));
    final writer =
        _SpikeEncryptedDb(dbFile, dekHex: _testDekHex, targetVersion: 1);
    await writer.customStatement(
      'INSERT INTO notes (id, title, body) VALUES (?, ?, ?)',
      ['n1', 'Nota protegida', 'Contenido clinico cifrado'],
    );
    await writer.close();

    // 1. Apertura sin clave debe fallar al leer sqlite_master.
    final unkeyed = raw_sqlite.sqlite3.open(dbFile.path);
    try {
      expect(
        () => unkeyed.select('SELECT count(*) FROM sqlite_master;'),
        throwsA(isA<raw_sqlite.SqliteException>()),
      );
    } finally {
      unkeyed.close();
    }

    // 2. Apertura con DEK incorrecta debe fallar.
    final wrongKeyDb = raw_sqlite.sqlite3.open(dbFile.path);
    try {
      _applySqlCipherV4Key(wrongKeyDb, _wrongDekHex);
      expect(
        () => wrongKeyDb.select('SELECT count(*) FROM notes;'),
        throwsA(isA<raw_sqlite.SqliteException>()),
      );
    } finally {
      wrongKeyDb.close();
    }

    // 3. Apertura con DEK correcta recupera el registro íntegro.
    final reader =
        _SpikeEncryptedDb(dbFile, dekHex: _testDekHex, targetVersion: 1);
    try {
      final row = await reader
          .customSelect('SELECT title, body FROM notes WHERE id = ?',
              variables: [const Variable<String>('n1')])
          .getSingle();
      expect(row.read<String>('title'), 'Nota protegida');
      expect(row.read<String>('body'), 'Contenido clinico cifrado');
    } finally {
      await reader.close();
    }
  });

  test('migración transaccional v1 -> v2 en Drift preserva datos cifrados',
      () async {
    final dbFile = File(p.join(tempDir.path, 'migrated.db'));

    final v1 = _SpikeEncryptedDb(dbFile, dekHex: _testDekHex, targetVersion: 1);
    await v1.customStatement(
      'INSERT INTO notes (id, title, body) VALUES (?, ?, ?)',
      ['n1', 'Nota v1', 'Registro previo a migracion'],
    );
    await v1.close();

    final v2 = _SpikeEncryptedDb(dbFile, dekHex: _testDekHex, targetVersion: 2);
    try {
      final row = await v2
          .customSelect('SELECT id, title, body, status FROM notes WHERE id = ?',
              variables: [const Variable<String>('n1')])
          .getSingle();
      expect(row.read<String>('title'), 'Nota v1');
      expect(row.read<String>('body'), 'Registro previo a migracion');
      expect(row.read<String>('status'), 'draft');
    } finally {
      await v2.close();
    }

    // Tras migrar a v2, el archivo sigue cifrado en disco.
    final rawBytes = await dbFile.readAsBytes();
    expect(_containsUtf8(rawBytes, 'SQLite format 3'), isFalse);
    expect(_containsUtf8(rawBytes, 'Registro previo'), isFalse);
  });
}
