import 'dart:convert';

import 'package:drift/drift.dart';

import '../../templates/models/field_type.dart';
import '../../templates/models/note_fragment.dart';
import '../../templates/models/note_models.dart';
import '../mednexo_database.dart';
import 'drift_note_fragment_repository.dart';

/// Nota con sus fragmentos de libreta.
class NoteWithFragments {
  const NoteWithFragments({
    required this.note,
    required this.fragments,
  });

  final Note note;
  final List<NoteFragment> fragments;
}

/// Criterios de ordenación disponibles para el listado de notas locales.
enum NoteSortOrder {
  updatedDesc('updated_at DESC, id DESC'),
  updatedAsc('updated_at ASC, id ASC'),
  createdDesc('created_at DESC, id DESC'),
  titleAsc('lower(title) ASC, updated_at DESC');

  const NoteSortOrder(this.sqlOrderBy);

  final String sqlOrderBy;
}

/// Repositorio transaccional de [Note] y [NoteFieldValue] sobre [MedNexoDatabase]
/// con indexación sincronizada en `notes_fts` (todo dentro del archivo cifrado).
///
/// Provee la capa de persistencia base que consumirá `#16` para CRUD, listado,
/// búsqueda y pantalla de detalle.
class DriftNoteRepository {
  DriftNoteRepository(this.db);

  final MedNexoDatabase db;

  /// Guarda o actualiza una [Note], sus [NoteFieldValue] y su entrada en `notes_fts`
  /// dentro de una única transacción atómica.
  Future<void> saveNote(Note note) async {
    await db.transaction(() async {
      await _saveNoteInternal(note);
    });
  }

  /// Guarda la nota y reemplaza sus fragmentos en una única transacción.
  Future<void> saveNoteWithFragments(
    Note note,
    List<NoteFragment> fragments,
  ) async {
    await db.transaction(() async {
      await _saveNoteInternal(note);
      await DriftNoteFragmentRepository(db).replaceFragmentsInTransaction(
        note.id,
        fragments,
      );
    });
  }

  Future<void> _saveNoteInternal(Note note) async {
    await db.customStatement(
      '''
      INSERT INTO notes (
          id,
          patient_id,
          encounter_id,
          template_id,
          template_version,
          contract_version,
          title,
          status,
          created_at,
          updated_at,
          deleted_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
          patient_id = excluded.patient_id,
          encounter_id = excluded.encounter_id,
          template_id = excluded.template_id,
          template_version = excluded.template_version,
          contract_version = excluded.contract_version,
          title = excluded.title,
          status = excluded.status,
          updated_at = excluded.updated_at,
          deleted_at = excluded.deleted_at
        ''',
        [
          note.id,
          note.patientId,
          note.encounterId,
          note.templateId,
          note.templateVersion,
          note.contractVersion,
          note.title,
          note.status.wireName,
          note.createdAt.toUtc().toIso8601String(),
          note.updatedAt.toUtc().toIso8601String(),
          note.deletedAt?.toUtc().toIso8601String(),
        ],
      );

      await db.customStatement(
        'DELETE FROM note_field_values WHERE note_id = ?',
        [note.id],
      );

      final searchableParts = <String>[];
      for (final item in note.values) {
        final searchable = extractSearchableText(item);
        if (searchable.isNotEmpty) {
          searchableParts.add(searchable);
        }
        await db.customStatement(
          '''
          INSERT INTO note_field_values (
            note_id, field_key, field_type, value_json, searchable_text, source
          ) VALUES (?, ?, ?, ?, ?, ?)
          ''',
          [
            note.id,
            item.fieldKey,
            item.fieldType.wireName,
            item.value == null ? null : jsonEncode(item.value),
            searchable,
            item.source.wireName,
          ],
        );
      }

      // Mantiene `notes_fts` 100 % sincronizado dentro de la misma BD cifrada.
      await db.customStatement(
        'DELETE FROM notes_fts WHERE note_id = ?',
        [note.id],
      );
      if (note.deletedAt == null) {
        await db.customStatement(
          'INSERT INTO notes_fts (note_id, title, body) VALUES (?, ?, ?)',
          [note.id, note.title, searchableParts.join(' ')],
        );
      }
  }

  /// Obtiene una nota completa por [id], o `null` si no existe (o está borrada).
  Future<Note?> getNoteById(
    String id, {
    bool includeDeleted = false,
  }) async {
    final deletedClause = includeDeleted ? '' : 'AND deleted_at IS NULL';
    final rows = await db
        .customSelect(
          'SELECT * FROM notes WHERE id = ? $deletedClause LIMIT 1',
          variables: [Variable<String>(id)],
        )
        .get();
    if (rows.isEmpty) return null;

    final valuesMap = await _loadValuesByNoteIds([id]);
    return _hydrateNote(rows.first, valuesMap[id] ?? const []);
  }

  /// Obtiene la nota junto con sus fragmentos de libreta.
  Future<NoteWithFragments?> getNoteWithFragments(
    String id, {
    bool includeDeleted = false,
  }) async {
    final note = await getNoteById(id, includeDeleted: includeDeleted);
    if (note == null) return null;
    final fragments =
        await DriftNoteFragmentRepository(db).listFragments(id);
    return NoteWithFragments(note: note, fragments: fragments);
  }

  /// Lista notas ordenadas según [sortOrder] con filtros opcionales.
  Future<List<Note>> listNotes({
    bool includeDeleted = false,
    NoteStatus? status,
    String? templateId,
    String? patientId,
    NoteSortOrder sortOrder = NoteSortOrder.updatedDesc,
    int? limit,
    int? offset,
  }) async {
    final clauses = <String>[];
    final vars = <Variable<Object>>[];
    if (!includeDeleted) {
      clauses.add('deleted_at IS NULL');
    }
    if (status != null) {
      clauses.add('status = ?');
      vars.add(Variable<String>(status.wireName));
    }
    if (templateId != null && templateId.isNotEmpty) {
      clauses.add('template_id = ?');
      vars.add(Variable<String>(templateId));
    }
    if (patientId != null && patientId.isNotEmpty) {
      clauses.add('patient_id = ?');
      vars.add(Variable<String>(patientId));
    }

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
          'SELECT * FROM notes $where ORDER BY ${sortOrder.sqlOrderBy}$pagination',
          variables: vars,
        )
        .get();
    if (rows.isEmpty) return const [];

    final ids = rows.map((r) => r.read<String>('id')).toList();
    final valuesMap = await _loadValuesByNoteIds(ids);
    return rows
        .map((r) => _hydrateNote(r, valuesMap[r.read<String>('id')] ?? const []))
        .toList(growable: false);
  }

  /// Lista las notas de un paciente, útil para el timeline de #208.
  Future<List<Note>> listNotesByPatient(
    String patientId, {
    bool includeDeleted = false,
    NoteSortOrder sortOrder = NoteSortOrder.updatedDesc,
    int? limit,
    int? offset,
  }) =>
      listNotes(
        patientId: patientId,
        includeDeleted: includeDeleted,
        sortOrder: sortOrder,
        limit: limit,
        offset: offset,
      );

  /// Busca notas activas usando `FTS5` (sin tildes, prefijos por palabra) dentro
  /// de la BD cifrada.
  Future<List<Note>> searchNotes(String query, {int limit = 50}) async {
    final ftsQuery = buildSafeFtsQuery(query);
    if (ftsQuery == null) {
      return listNotes(limit: limit);
    }

    final rows = await db
        .customSelect(
          '''
          SELECT n.*
          FROM notes_fts f
          INNER JOIN notes n ON n.id = f.note_id
          WHERE notes_fts MATCH ? AND n.deleted_at IS NULL
          ORDER BY bm25(notes_fts), n.updated_at DESC
          LIMIT ?
          ''',
          variables: [Variable<String>(ftsQuery), Variable<int>(limit)],
        )
        .get();
    if (rows.isEmpty) return const [];

    final ids = rows.map((r) => r.read<String>('id')).toList();
    final valuesMap = await _loadValuesByNoteIds(ids);
    return rows
        .map((r) => _hydrateNote(r, valuesMap[r.read<String>('id')] ?? const []))
        .toList(growable: false);
  }

  /// Marca una nota como borrada (soft-delete) y la retira de `notes_fts`.
  Future<bool> softDeleteNote(String id, {DateTime? now}) async {
    final ts = (now ?? DateTime.now()).toUtc().toIso8601String();
    return db.transaction(() async {
      final updated = await db.customUpdate(
        '''
        UPDATE notes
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
          'DELETE FROM notes_fts WHERE note_id = ?',
          [id],
        );
      }
      return updated > 0;
    });
  }

  /// Restaura una nota borrada suavemente (`deleted_at = NULL`) y la reindexa
  /// en `notes_fts` dentro de la misma transacción.
  Future<bool> restoreNote(String id, {DateTime? now}) async {
    final ts = (now ?? DateTime.now()).toUtc().toIso8601String();
    return db.transaction(() async {
      final updated = await db.customUpdate(
        '''
        UPDATE notes
        SET deleted_at = NULL, updated_at = ?
        WHERE id = ? AND deleted_at IS NOT NULL
        ''',
        variables: [
          Variable<String>(ts),
          Variable<String>(id),
        ],
      );
      if (updated == 0) return false;

      final restored = await getNoteById(id);
      if (restored != null) {
        final body = restored.values
            .map(extractSearchableText)
            .where((part) => part.isNotEmpty)
            .join(' ');
        await db.customStatement(
          'DELETE FROM notes_fts WHERE note_id = ?',
          [id],
        );
        await db.customStatement(
          'INSERT INTO notes_fts (note_id, title, body) VALUES (?, ?, ?)',
          [restored.id, restored.title, body],
        );
      }
      return true;
    });
  }

  /// Elimina físicamente una nota, sus valores (CASCADE) y su entrada FTS5.
  Future<bool> hardDeleteNote(String id) async {
    return db.transaction(() async {
      await db.customStatement(
        'DELETE FROM notes_fts WHERE note_id = ?',
        [id],
      );
      final deleted = await db.customUpdate(
        'DELETE FROM notes WHERE id = ?',
        variables: [Variable<String>(id)],
      );
      return deleted > 0;
    });
  }

  /// Cuenta notas almacenadas localmente.
  Future<int> countNotes({bool includeDeleted = false}) async {
    final where = includeDeleted ? '' : 'WHERE deleted_at IS NULL';
    final row = await db
        .customSelect('SELECT count(*) AS total FROM notes $where')
        .getSingle();
    return row.read<int>('total');
  }

  /// Convierte un [NoteFieldValue] en texto plano indexable por FTS5.
  static String extractSearchableText(NoteFieldValue field) {
    final val = field.value;
    if (val == null) return '';
    if (val is String) return val.trim();
    if (val is num) return val.toString();
    if (val is bool) return val ? 'si' : 'no';
    if (val is List) {
      return val.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).join(' ');
    }
    return val.toString().trim();
  }

  /// Sanitiza una consulta libre de usuario en una expresión FTS5 segura por
  /// prefijos (`"termino1"* AND "termino2"*`), evitando errores con operadores.
  static String? buildSafeFtsQuery(String rawQuery) {
    final cleaned = rawQuery
        .replaceAll(RegExp(r'''["'*^:()\-/\\.,;!?@#\$%&+=\[\]{}|<>~`]+'''), ' ')
        .trim();
    if (cleaned.isEmpty) return null;
    final tokens = cleaned
        .split(RegExp(r'\s+'))
        .where((token) => token.isNotEmpty)
        .toList(growable: false);
    if (tokens.isEmpty) return null;
    return tokens.map((token) => '"$token"*').join(' AND ');
  }

  Future<Map<String, List<NoteFieldValue>>> _loadValuesByNoteIds(
    List<String> noteIds,
  ) async {
    if (noteIds.isEmpty) return const {};
    final placeholders = List.filled(noteIds.length, '?').join(', ');
    final rows = await db
        .customSelect(
          '''
          SELECT * FROM note_field_values
          WHERE note_id IN ($placeholders)
          ORDER BY note_id ASC, field_key ASC
          ''',
          variables: [for (final id in noteIds) Variable<String>(id)],
        )
        .get();

    final map = <String, List<NoteFieldValue>>{};
    for (final row in rows) {
      final noteId = row.read<String>('note_id');
      final fieldType = FieldType.tryParse(row.read<String>('field_type')) ??
          FieldType.text;
      final source = NoteValueSource.tryParse(row.read<String>('source')) ??
          NoteValueSource.manual;
      final valueJson = row.readNullable<String>('value_json');
      Object? decodedValue;
      if (valueJson != null) {
        final raw = jsonDecode(valueJson);
        if (raw is List) {
          decodedValue = raw.map((e) => e.toString()).toList(growable: false);
        } else {
          decodedValue = raw;
        }
      }

      map.putIfAbsent(noteId, () => []).add(
            NoteFieldValue(
              fieldKey: row.read<String>('field_key'),
              fieldType: fieldType,
              value: decodedValue,
              source: source,
            ),
          );
    }
    return map;
  }

  Note _hydrateNote(QueryRow row, List<NoteFieldValue> values) {
    final status = NoteStatus.tryParse(row.read<String>('status')) ??
        NoteStatus.draft;
    final deletedRaw = row.readNullable<String>('deleted_at');

    return Note(
      id: row.read<String>('id'),
      patientId: row.read<String>('patient_id'),
      encounterId: row.readNullable<String>('encounter_id'),
      templateId: row.read<String>('template_id'),
      templateVersion: row.read<int>('template_version'),
      contractVersion: row.read<int>('contract_version'),
      title: row.read<String>('title'),
      status: status,
      values: List.unmodifiable(values),
      createdAt: DateTime.parse(row.read<String>('created_at')).toUtc(),
      updatedAt: DateTime.parse(row.read<String>('updated_at')).toUtc(),
      deletedAt: deletedRaw == null ? null : DateTime.parse(deletedRaw).toUtc(),
    );
  }
}
