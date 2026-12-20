import 'package:drift/drift.dart';

import '../../patients/models/encounter.dart';
import '../../platform/storage/clinical_storage.dart';
import '../mednexo_database.dart';

/// Repositorio cifrado de encuentros/episodios por paciente.
class DriftEncounterRepository implements EncounterRepository {
  DriftEncounterRepository(this.db);

  final MedNexoDatabase db;

  Future<void> saveEncounter(Encounter encounter) async {
    await db.customStatement(
      '''
      INSERT INTO encounters (
        id, patient_id, occurred_at, type, reason, specialty, location,
        created_at, updated_at, deleted_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        patient_id = excluded.patient_id,
        occurred_at = excluded.occurred_at,
        type = excluded.type,
        reason = excluded.reason,
        specialty = excluded.specialty,
        location = excluded.location,
        updated_at = excluded.updated_at,
        deleted_at = excluded.deleted_at
      ''',
      [
        encounter.id,
        encounter.patientId,
        encounter.occurredAt.toUtc().toIso8601String(),
        encounter.type.wireName,
        encounter.reason,
        encounter.specialty,
        encounter.location,
        encounter.createdAt.toUtc().toIso8601String(),
        encounter.updatedAt.toUtc().toIso8601String(),
        encounter.deletedAt?.toUtc().toIso8601String(),
      ],
    );
  }

  Future<Encounter?> getEncounterById(
    String id, {
    bool includeDeleted = false,
  }) async {
    final deletedClause = includeDeleted ? '' : 'AND deleted_at IS NULL';
    final rows = await db
        .customSelect(
          'SELECT * FROM encounters WHERE id = ? $deletedClause LIMIT 1',
          variables: [Variable<String>(id)],
        )
        .get();
    if (rows.isEmpty) return null;
    return _hydrateEncounter(rows.first);
  }

  @override
  Future<List<Encounter>> listEncountersByPatient(
    String patientId, {
    bool includeDeleted = false,
    int? limit,
    int? offset,
  }) async {
    final clauses = <String>['patient_id = ?'];
    final vars = <Variable<Object>>[Variable<String>(patientId)];
    if (!includeDeleted) clauses.add('deleted_at IS NULL');
    final pagination = StringBuffer();
    if (limit != null) {
      pagination.write(' LIMIT ?');
      vars.add(Variable<int>(limit));
      if (offset != null) {
        pagination.write(' OFFSET ?');
        vars.add(Variable<int>(offset));
      }
    }
    final rows = await db
        .customSelect(
          '''
          SELECT * FROM encounters
          WHERE ${clauses.join(' AND ')}
          ORDER BY occurred_at DESC, id DESC$pagination
          ''',
          variables: vars,
        )
        .get();
    return rows.map(_hydrateEncounter).toList(growable: false);
  }

  Future<bool> softDeleteEncounter(String id, {DateTime? now}) async {
    final ts = (now ?? DateTime.now()).toUtc().toIso8601String();
    final updated = await db.customUpdate(
      '''
      UPDATE encounters
      SET deleted_at = ?, updated_at = ?
      WHERE id = ? AND deleted_at IS NULL
      ''',
      variables: [
        Variable<String>(ts),
        Variable<String>(ts),
        Variable<String>(id),
      ],
    );
    return updated > 0;
  }

  Future<bool> restoreEncounter(String id, {DateTime? now}) async {
    final ts = (now ?? DateTime.now()).toUtc().toIso8601String();
    final updated = await db.customUpdate(
      '''
      UPDATE encounters
      SET deleted_at = NULL, updated_at = ?
      WHERE id = ? AND deleted_at IS NOT NULL
      ''',
      variables: [Variable<String>(ts), Variable<String>(id)],
    );
    return updated > 0;
  }

  Encounter _hydrateEncounter(QueryRow row) {
    final deletedRaw = row.readNullable<String>('deleted_at');
    final type = EncounterType.tryParse(row.read<String>('type')) ??
        EncounterType.other;
    return Encounter(
      id: row.read<String>('id'),
      patientId: row.read<String>('patient_id'),
      occurredAt: DateTime.parse(row.read<String>('occurred_at')).toUtc(),
      type: type,
      reason: row.readNullable<String>('reason'),
      specialty: row.readNullable<String>('specialty'),
      location: row.readNullable<String>('location'),
      createdAt: DateTime.parse(row.read<String>('created_at')).toUtc(),
      updatedAt: DateTime.parse(row.read<String>('updated_at')).toUtc(),
      deletedAt: deletedRaw == null ? null : DateTime.parse(deletedRaw).toUtc(),
    );
  }
}
