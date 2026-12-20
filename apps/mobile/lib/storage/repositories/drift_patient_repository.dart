import 'package:drift/drift.dart';

import '../../patients/models/patient.dart';
import '../../platform/storage/clinical_storage.dart';
import '../mednexo_database.dart';
import 'drift_note_repository.dart';

/// Repositorio cifrado de pacientes y su índice FTS local.
///
/// La búsqueda por nombre/documento vive exclusivamente en la BD SQLCipher;
/// nunca se envía al servidor.
class DriftPatientRepository implements PatientRepository {
  DriftPatientRepository(this.db);

  final MedNexoDatabase db;

  @override
  Future<void> savePatient(Patient patient) async {
    await db.transaction(() async {
      await db.customStatement(
        '''
        INSERT INTO patients (
          id, display_name, first_names, last_names, document_type,
          document_number, birth_date, sex, phone, email, address, notes,
          is_placeholder, created_at, updated_at, deleted_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
          display_name = excluded.display_name,
          first_names = excluded.first_names,
          last_names = excluded.last_names,
          document_type = excluded.document_type,
          document_number = excluded.document_number,
          birth_date = excluded.birth_date,
          sex = excluded.sex,
          phone = excluded.phone,
          email = excluded.email,
          address = excluded.address,
          notes = excluded.notes,
          is_placeholder = excluded.is_placeholder,
          updated_at = excluded.updated_at,
          deleted_at = excluded.deleted_at
        ''',
        [
          patient.id,
          patient.displayName,
          patient.firstNames,
          patient.lastNames,
          patient.documentType?.wireName,
          patient.documentNumber,
          patient.birthDate,
          patient.sex?.wireName,
          patient.phone,
          patient.email,
          patient.address,
          patient.notes,
          patient.isPlaceholder ? 1 : 0,
          patient.createdAt.toUtc().toIso8601String(),
          patient.updatedAt.toUtc().toIso8601String(),
          patient.deletedAt?.toUtc().toIso8601String(),
        ],
      );

      await db.customStatement(
        'DELETE FROM patients_fts WHERE patient_id = ?',
        [patient.id],
      );
      if (!patient.isDeleted) {
        await db.customStatement(
          'INSERT INTO patients_fts (patient_id, display_name, document_number) VALUES (?, ?, ?)',
          [
            patient.id,
            patient.displayName,
            patient.documentNumber ?? '',
          ],
        );
      }
    });
  }

  @override
  Future<Patient?> getPatientById(
    String id, {
    bool includeDeleted = false,
  }) async {
    final deletedClause = includeDeleted ? '' : 'AND deleted_at IS NULL';
    final rows = await db
        .customSelect(
          'SELECT * FROM patients WHERE id = ? $deletedClause LIMIT 1',
          variables: [Variable<String>(id)],
        )
        .get();
    if (rows.isEmpty) return null;
    return _hydratePatient(rows.first);
  }

  @override
  Future<List<Patient>> listPatients({
    bool includeDeleted = false,
    bool includePlaceholder = true,
    int? limit,
    int? offset,
  }) async {
    final clauses = <String>[];
    final vars = <Variable<Object>>[];
    if (!includeDeleted) clauses.add('deleted_at IS NULL');
    if (!includePlaceholder) clauses.add('is_placeholder = 0');
    final where = clauses.isEmpty ? '' : 'WHERE ${clauses.join(' AND ')}';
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
          'SELECT * FROM patients $where ORDER BY lower(display_name), id$pagination',
          variables: vars,
        )
        .get();
    return rows.map(_hydratePatient).toList(growable: false);
  }

  @override
  Future<List<Patient>> searchPatients(
    String query, {
    int limit = 50,
    bool includePlaceholder = true,
  }) async {
    final ftsQuery = DriftNoteRepository.buildSafeFtsQuery(query);
    if (ftsQuery == null) {
      return listPatients(
        limit: limit,
        includePlaceholder: includePlaceholder,
      );
    }
    final placeholderClause =
        includePlaceholder ? '' : 'AND p.is_placeholder = 0';
    final rows = await db
        .customSelect(
          '''
          SELECT p.*
          FROM patients_fts f
          INNER JOIN patients p ON p.id = f.patient_id
          WHERE patients_fts MATCH ?
            AND p.deleted_at IS NULL
            $placeholderClause
          ORDER BY bm25(patients_fts), lower(p.display_name)
          LIMIT ?
          ''',
          variables: [Variable<String>(ftsQuery), Variable<int>(limit)],
        )
        .get();
    return rows.map(_hydratePatient).toList(growable: false);
  }

  Future<bool> softDeletePatient(String id, {DateTime? now}) async {
    final ts = (now ?? DateTime.now()).toUtc().toIso8601String();
    return db.transaction(() async {
      final updated = await db.customUpdate(
        '''
        UPDATE patients
        SET deleted_at = ?, updated_at = ?
        WHERE id = ? AND deleted_at IS NULL
        ''',
        variables: [
          Variable<String>(ts),
          Variable<String>(ts),
          Variable<String>(id),
        ],
      );
      if (updated > 0) {
        await db.customStatement(
          'DELETE FROM patients_fts WHERE patient_id = ?',
          [id],
        );
      }
      return updated > 0;
    });
  }

  Future<bool> restorePatient(String id, {DateTime? now}) async {
    final ts = (now ?? DateTime.now()).toUtc().toIso8601String();
    return db.transaction(() async {
      final updated = await db.customUpdate(
        '''
        UPDATE patients
        SET deleted_at = NULL, updated_at = ?
        WHERE id = ? AND deleted_at IS NOT NULL
        ''',
        variables: [Variable<String>(ts), Variable<String>(id)],
      );
      if (updated == 0) return false;
      final patient = await getPatientById(id, includeDeleted: true);
      if (patient != null) {
        await db.customStatement(
          'INSERT INTO patients_fts (patient_id, display_name, document_number) VALUES (?, ?, ?)',
          [patient.id, patient.displayName, patient.documentNumber ?? ''],
        );
      }
      return true;
    });
  }

  /// Borra definitivamente un paciente y todo su contenido clínico local.
  ///
  /// Las notas se eliminan antes que el paciente para respetar
  /// `ON DELETE RESTRICT`; los valores/fragmentos caen por cascada.
  Future<bool> purgePatient(String id) async {
    return db.transaction(() async {
      final noteRows = await db.customSelect(
        'SELECT id FROM notes WHERE patient_id = ?',
        variables: [Variable<String>(id)],
      ).get();
      final noteIds = noteRows.map((r) => r.read<String>('id')).toList();

      for (final noteId in noteIds) {
        await db.customStatement(
          'DELETE FROM notes_fts WHERE note_id = ?',
          [noteId],
        );
      }
      if (noteIds.isNotEmpty) {
        final placeholders = List.filled(noteIds.length, '?').join(', ');
        await db.customStatement(
          'DELETE FROM notes WHERE id IN ($placeholders)',
          noteIds,
        );
      }

      // El draft referencia al paciente con RESTRICT; se elimina antes.
      await db.customStatement(
        'DELETE FROM note_autosave_draft WHERE patient_id = ?',
        [id],
      );

      await db.customStatement(
        'DELETE FROM encounters WHERE patient_id = ?',
        [id],
      );
      await db.customStatement(
        'DELETE FROM patients_fts WHERE patient_id = ?',
        [id],
      );
      final deleted = await db.customUpdate(
        'DELETE FROM patients WHERE id = ?',
        variables: [Variable<String>(id)],
      );
      return deleted > 0;
    });
  }

  Future<int> countPatients({bool includeDeleted = false}) async {
    final where = includeDeleted ? '' : 'WHERE deleted_at IS NULL';
    final row = await db
        .customSelect('SELECT count(*) AS total FROM patients $where')
        .getSingle();
    return row.read<int>('total');
  }

  Patient _hydratePatient(QueryRow row) {
    final deletedRaw = row.readNullable<String>('deleted_at');
    return Patient(
      id: row.read<String>('id'),
      displayName: row.read<String>('display_name'),
      firstNames: row.readNullable<String>('first_names'),
      lastNames: row.readNullable<String>('last_names'),
      documentType:
          PatientDocumentType.tryParse(row.readNullable<String>('document_type')),
      documentNumber: row.readNullable<String>('document_number'),
      birthDate: row.readNullable<String>('birth_date'),
      sex: PatientSex.tryParse(row.readNullable<String>('sex')),
      phone: row.readNullable<String>('phone'),
      email: row.readNullable<String>('email'),
      address: row.readNullable<String>('address'),
      notes: row.readNullable<String>('notes'),
      isPlaceholder: row.read<int>('is_placeholder') == 1,
      createdAt: DateTime.parse(row.read<String>('created_at')).toUtc(),
      updatedAt: DateTime.parse(row.read<String>('updated_at')).toUtc(),
      deletedAt: deletedRaw == null ? null : DateTime.parse(deletedRaw).toUtc(),
    );
  }
}
