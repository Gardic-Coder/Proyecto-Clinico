import 'package:drift/drift.dart';

import '../schema/schema_v1.dart';
import '../schema/schema_v2.dart';
import '../schema/schema_v3.dart';
import '../schema/schema_v4.dart';
import '../storage_exceptions.dart';

/// Versión actual del esquema de la base de datos local cifrada (`db_schema_version`).
///
/// Independiente de `contract_version` y `template_version` (ADR 0006 §2.3).
const int kCurrentDbSchemaVersion = SchemaV4.version;

/// Acción individual de migración *forward-only* de `targetVersion - 1` a `targetVersion`.
typedef SchemaMigrationStep = Future<void> Function(GeneratedDatabase db);

/// Plan declarativo y transaccional de migraciones *forward-only* (`v1 -> v2 -> ...`).
class DatabaseMigrationPlan {
  const DatabaseMigrationPlan({
    this.steps = const <int, SchemaMigrationStep>{},
  });

  /// Plan oficial de producción para [kCurrentDbSchemaVersion].
  static const DatabaseMigrationPlan production = DatabaseMigrationPlan(
    steps: {
      SchemaV2.version: _migrateToV2,
      SchemaV3.version: _migrateToV3,
      SchemaV4.version: _migrateToV4,
    },
  );

  static Future<void> _migrateToV2(GeneratedDatabase db) async {
    for (final statement in SchemaV2.statements) {
      await db.customStatement(statement);
    }
  }

  static Future<void> _migrateToV3(GeneratedDatabase db) async {
    for (final statement in SchemaV3.statements) {
      await db.customStatement(statement);
    }
  }

  static Future<void> _migrateToV4(GeneratedDatabase db) async {
    for (final statement in SchemaV4.statements) {
      await db.customStatement(statement);
    }
  }

  /// Mapa ordenado por versión destino (`targetVersion`: ejecuta `targetVersion - 1 -> targetVersion`).
  final Map<int, SchemaMigrationStep> steps;

  /// Crea el esquema inicial `v1` dentro de una transacción.
  Future<void> createInitialSchema(GeneratedDatabase db) async {
    await db.transaction(() async {
      for (final statement in SchemaV1.statements) {
        await db.customStatement(statement);
      }
    });
  }

  /// Ejecuta secuencialmente cada migración desde [from] hasta [to] dentro de
  /// una transacción atómica y valida integridad de claves foráneas al finalizar.
  Future<void> upgrade(
    GeneratedDatabase db, {
    required int from,
    required int to,
  }) async {
    if (to < from) {
      throw DatabaseMigrationException(
        'No se soportan downgrades de esquema local (v$from -> v$to).',
        fromVersion: from,
        toVersion: to,
      );
    }
    if (from == to) return;

    try {
      // v3 reconstruye `notes` y `note_autosave_draft`; SQLite exige desactivar
      // FKs durante el rebuild y volver a verificarlas al terminar.
      await db.customStatement('PRAGMA foreign_keys = OFF;');
      try {
        await db.transaction(() async {
          for (var nextVersion = from + 1; nextVersion <= to; nextVersion++) {
            final step = steps[nextVersion];
            if (step == null) {
              throw DatabaseMigrationException(
                'Falta definir la migración hacia v$nextVersion.',
                fromVersion: nextVersion - 1,
                toVersion: nextVersion,
              );
            }
            await step(db);
          }
        });
      } finally {
        await db.customStatement('PRAGMA foreign_keys = ON;');
      }

      final fkIssues = await db.customSelect('PRAGMA foreign_key_check;').get();
      if (fkIssues.isNotEmpty) {
        throw DatabaseMigrationException(
          'La migración violó integridad referencial (${fkIssues.length} conflictos).',
          fromVersion: from,
          toVersion: to,
        );
      }
    } on DatabaseMigrationException {
      rethrow;
    } catch (e) {
      throw DatabaseMigrationException(
        'Falló la migración transaccional de esquema v$from -> v$to.',
        fromVersion: from,
        toVersion: to,
        cause: e,
      );
    }
  }
}
