import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:sqlite3/sqlite3.dart' as raw_sqlite;

import 'dek_manager.dart';
import 'migrations/database_migrations.dart';
import 'schema/schema_v1.dart';
import 'storage_exceptions.dart';

/// Base de datos clínica local cifrada de MedNexo (`Drift` + `sqlite3mc` en modo
/// SQLCipher v4, sin generación `.g.dart`).
///
/// Cumple ADR 0005, ADR 0006 y ADR 0009:
/// - Cifrado completo de datos e índices (`FTS5`) con AES-256-CBC + HMAC-SHA512.
/// - Clave DEK raw de 256 bits (`PRAGMA key = "x'...'"`).
/// - Verificación inmediata de cipher y descifrado antes de cualquier migración.
/// - Migraciones *forward-only* transaccionales con verificación de FKs.
class MedNexoDatabase extends GeneratedDatabase {
  MedNexoDatabase._(
    super.executor, {
    required this.targetSchemaVersion,
    required this.migrationPlan,
    this.databaseFile,
  });

  final int targetSchemaVersion;
  final DatabaseMigrationPlan migrationPlan;
  final File? databaseFile;

  /// Abre (o crea si no existe) una base de datos cifrada en [file] usando
  /// [dekHex] (64 caracteres hexadecimales = 256 bits).
  ///
  /// Fuerza la validación inmediata del cifrado SQLCipher v4 y la apertura
  /// antes de devolver la instancia. Si falla el descifrado, cierra el handle
  /// sin modificar ni eliminar [file] y lanza [DatabaseDecryptionException].
  static Future<MedNexoDatabase> openFile(
    File file, {
    required String dekHex,
    int schemaVersion = kCurrentDbSchemaVersion,
    DatabaseMigrationPlan migrationPlan = DatabaseMigrationPlan.production,
    bool logStatements = false,
  }) async {
    final normalizedDek = dekHex.trim().toLowerCase();
    if (!DekManager.isValidDekHex(normalizedDek)) {
      throw const DatabaseDecryptionException(
        'La DEK proporcionada no es un valor hexadecimal válido de 256 bits.',
        reason: DecryptionFailureReason.corruptedKey,
      );
    }

    final parentDir = file.parent;
    if (!await parentDir.exists()) {
      await parentDir.create(recursive: true);
    }

    File? migrationBackup;
    if (await file.exists()) {
      final existingVersion = _readUserVersionSync(file, normalizedDek);
      if (existingVersion != null && existingVersion < schemaVersion) {
        migrationBackup = File(
          '${file.path}.pre-migration-v$existingVersion-to-v$schemaVersion.bak',
        );
        await _copyDatabaseFiles(file, migrationBackup);
      }
    }

    final executor = NativeDatabase(
      file,
      logStatements: logStatements,
      setup: (rawDb) {
        _configureSqlCipherV4(rawDb, normalizedDek);
      },
    );

    final db = MedNexoDatabase._(
      executor,
      targetSchemaVersion: schemaVersion,
      migrationPlan: migrationPlan,
      databaseFile: file,
    );

    try {
      // Fuerza la ejecución de `setup` y de `MigrationStrategy` de forma síncrona
      // en el arranque para detectar fallos de Keystore/descifrado al instante.
      await db.customSelect('SELECT 1;').getSingle();
      return db;
    } catch (e) {
      try {
        await db.close();
      } catch (_) {
        // Ignorar errores al cerrar una conexión que nunca llegó a abrirse bien.
      }
      if (migrationBackup != null) {
        await _restoreDatabaseFiles(file, migrationBackup);
      }
      _rethrowClassified(e);
    }
  }

  /// Abre una instancia en memoria cifrada con [dekHex] útil para pruebas ligeras.
  static Future<MedNexoDatabase> openInMemory({
    required String dekHex,
    int schemaVersion = kCurrentDbSchemaVersion,
    DatabaseMigrationPlan migrationPlan = DatabaseMigrationPlan.production,
  }) async {
    final normalizedDek = dekHex.trim().toLowerCase();
    if (!DekManager.isValidDekHex(normalizedDek)) {
      throw const DatabaseDecryptionException(
        'La DEK proporcionada no es un valor hexadecimal válido de 256 bits.',
        reason: DecryptionFailureReason.corruptedKey,
      );
    }

    final executor = NativeDatabase.memory(
      setup: (rawDb) {
        _configureSqlCipherV4(rawDb, normalizedDek, enableWal: false);
      },
    );

    final db = MedNexoDatabase._(
      executor,
      targetSchemaVersion: schemaVersion,
      migrationPlan: migrationPlan,
    );

    try {
      await db.customSelect('SELECT 1;').getSingle();
      return db;
    } catch (e) {
      try {
        await db.close();
      } catch (_) {}
      _rethrowClassified(e);
    }
  }

  /// Lee `PRAGMA user_version` antes de abrir Drift para decidir si hay migración.
  ///
  /// Devuelve `null` si la BD no está disponible o la clave no permite leerla;
  /// en ese caso el flujo normal de apertura seguirá clasificando el error.
  static int? _readUserVersionSync(File file, String dekHex64) {
    raw_sqlite.Database? raw;
    try {
      raw = raw_sqlite.sqlite3.open(
        file.path,
        mode: raw_sqlite.OpenMode.readOnly,
      );
      raw.execute("PRAGMA cipher = 'sqlcipher';");
      raw.execute('PRAGMA legacy = 4;');
      raw.execute("PRAGMA key = \"x'$dekHex64'\";");
      final rows = raw.select('PRAGMA user_version;');
      if (rows.isEmpty) return null;
      final value = rows.first.values.first;
      return value is int ? value : int.tryParse('$value');
    } catch (_) {
      return null;
    } finally {
      raw?.close();
    }
  }

  /// Copia el archivo principal y sus sidecars WAL/SHM a [destination].
  ///
  /// Si un sidecar no existe en el origen, se elimina en el destino para no
  /// restaurar un WAL obsoleto.
  static Future<void> _copyDatabaseFiles(
    File source,
    File destination,
  ) async {
    for (final suffix in const ['', '-wal', '-shm']) {
      final from = File('${source.path}$suffix');
      final to = File('${destination.path}$suffix');
      if (await from.exists()) {
        await from.copy(to.path);
      } else if (await to.exists()) {
        await to.delete();
      }
    }
  }

  /// Restaura la copia previa cuando una migración falla.
  static Future<void> _restoreDatabaseFiles(
    File target,
    File backup,
  ) =>
      _copyDatabaseFiles(backup, target);

  static void _configureSqlCipherV4(
    raw_sqlite.Database rawDb,
    String dekHex64, {
    bool enableWal = true,
  }) {
    rawDb.execute("PRAGMA cipher = 'sqlcipher';");
    rawDb.execute('PRAGMA legacy = 4;');
    rawDb.execute("PRAGMA key = \"x'$dekHex64'\";");

    final cipherRows = rawDb.select('PRAGMA cipher;');
    final cipherValue = cipherRows.isEmpty
        ? ''
        : '${cipherRows.first.values.first}'.trim().toLowerCase();
    final legacyRows = rawDb.select('PRAGMA legacy;');
    final legacyValue = legacyRows.isEmpty
        ? ''
        : '${legacyRows.first.values.first}'.trim();

    if (cipherValue != 'sqlcipher' || legacyValue != '4') {
      throw DatabaseDecryptionException(
        'SQLite3MultipleCiphers no activó SQLCipher v4 '
        '(cipher="$cipherValue", legacy="$legacyValue").',
        reason: DecryptionFailureReason.cipherNotSqlCipherV4,
      );
    }

    try {
      rawDb.select('SELECT count(*) FROM sqlite_master;');
    } on raw_sqlite.SqliteException catch (e) {
      throw DatabaseDecryptionException(
        'No se pudo descifrar la base de datos clínica local con la clave provista.',
        reason: DecryptionFailureReason.invalidKeyOrCorruptedFile,
        cause: e,
      );
    }

    rawDb.execute('PRAGMA foreign_keys = ON;');
    rawDb.execute('PRAGMA busy_timeout = 5000;');
    if (enableWal) {
      rawDb.execute('PRAGMA journal_mode = WAL;');
    }
  }

  static Never _rethrowClassified(Object error) {
    if (error is DatabaseDecryptionException) throw error;
    if (error is DatabaseMigrationException) throw error;
    if (error is DriftWrappedException) {
      final inner = error.cause;
      if (inner is DatabaseDecryptionException) throw inner;
      if (inner is DatabaseMigrationException) throw inner;
      if (inner is raw_sqlite.SqliteException) {
        throw DatabaseDecryptionException(
          'Error SQLite al abrir la base de datos cifrada.',
          reason: DecryptionFailureReason.invalidKeyOrCorruptedFile,
          cause: inner,
        );
      }
    }
    if (error is raw_sqlite.SqliteException) {
      throw DatabaseDecryptionException(
        'Error SQLite al abrir la base de datos cifrada.',
        reason: DecryptionFailureReason.invalidKeyOrCorruptedFile,
        cause: error,
      );
    }
    Error.throwWithStackTrace(error, StackTrace.current);
  }

  @override
  int get schemaVersion => targetSchemaVersion;

  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (_) async {
          await migrationPlan.createInitialSchema(this);
          if (targetSchemaVersion > SchemaV1.version) {
            await migrationPlan.upgrade(
              this,
              from: SchemaV1.version,
              to: targetSchemaVersion,
            );
          }
        },
        onUpgrade: (_, from, to) async {
          await migrationPlan.upgrade(this, from: from, to: to);
        },
        beforeOpen: (_) async {
          await customStatement('PRAGMA foreign_keys = ON;');
        },
      );

  /// Fuerza un checkpoint WAL truncado (útil antes de cerrar o exportar backup `.mnx`).
  Future<void> checkpointWal() async {
    await customSelect('PRAGMA wal_checkpoint(TRUNCATE);').get();
  }

  /// Devuelve metadatos de diagnóstico del cifrado y versión (sin PII).
  Future<Map<String, String>> inspectCipherSettings() async {
    Future<String> readPragma(String pragma) async {
      final row = await customSelect('PRAGMA $pragma;').getSingle();
      return '${row.data.values.first}'.trim();
    }

    return {
      'cipher': (await readPragma('cipher')).toLowerCase(),
      'legacy': await readPragma('legacy'),
      'journal_mode': (await readPragma('journal_mode')).toLowerCase(),
      'foreign_keys': await readPragma('foreign_keys'),
      'user_version': await readPragma('user_version'),
    };
  }

  /// Ejecuta `PRAGMA integrity_check` y `PRAGMA foreign_key_check`.
  ///
  /// Lanza [StorageException] si detecta cualquier inconsistencia estructural.
  Future<void> verifyIntegrity() async {
    final integrityRows = await customSelect('PRAGMA integrity_check;').get();
    final integrityStatus = integrityRows.isEmpty
        ? 'empty'
        : '${integrityRows.first.data.values.first}'.trim().toLowerCase();
    if (integrityStatus != 'ok') {
      throw StorageException(
        'PRAGMA integrity_check falló: $integrityStatus',
      );
    }

    final fkRows = await customSelect('PRAGMA foreign_key_check;').get();
    if (fkRows.isNotEmpty) {
      throw StorageException(
        'PRAGMA foreign_key_check reportó ${fkRows.length} violaciones.',
      );
    }
  }
}
