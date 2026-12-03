import 'package:drift/drift.dart';

import '../../calculators/models/calculator_definition.dart';
import '../../calculators/registry/calculator_store.dart';
import '../mednexo_database.dart';

/// Implementación cifrada de [CalculatorStore] respaldada por [MedNexoDatabase]
/// (`Drift` + SQLCipher v4).
class DriftCalculatorStore implements CalculatorStore {
  DriftCalculatorStore(this.db);

  final MedNexoDatabase db;

  @override
  Future<List<CalculatorDefinition>> loadUserCalculators() async {
    final rows = await db
        .customSelect(
          'SELECT definition_json FROM user_calculators ORDER BY title ASC, id ASC',
        )
        .get();

    return rows
        .map(
          (row) => CalculatorDefinition.fromJsonString(
            row.read<String>('definition_json'),
          ).copyWith(origin: CalculatorOrigin.user),
        )
        .toList(growable: false);
  }

  @override
  Future<void> saveUserCalculator(CalculatorDefinition definition) async {
    final userDef = definition.copyWith(origin: CalculatorOrigin.user);
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final jsonPayload = userDef.toJsonString(pretty: false);

    await db.customStatement(
      '''
      INSERT INTO user_calculators (
        id,
        contract_version,
        version,
        title,
        category,
        definition_json,
        created_at,
        updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        contract_version = excluded.contract_version,
        version = excluded.version,
        title = excluded.title,
        category = excluded.category,
        definition_json = excluded.definition_json,
        updated_at = excluded.updated_at
      ''',
      [
        userDef.id,
        userDef.contractVersion,
        userDef.version,
        userDef.title,
        userDef.category,
        jsonPayload,
        nowIso,
        nowIso,
      ],
    );
  }

  @override
  Future<bool> deleteUserCalculator(String id) async {
    final deleted = await db.customUpdate(
      'DELETE FROM user_calculators WHERE id = ?',
      variables: [Variable<String>(id)],
    );
    return deleted > 0;
  }
}
