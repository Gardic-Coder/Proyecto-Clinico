import 'dart:convert';

import 'package:drift/drift.dart';

import '../../geometry/normalized_bbox.dart';
import '../../templates/models/note_fragment.dart';
import '../mednexo_database.dart';

/// Repositorio cifrado de fragmentos de nota.
class DriftNoteFragmentRepository {
  DriftNoteFragmentRepository(this.db);

  final MedNexoDatabase db;

  Future<List<NoteFragment>> listFragments(
    String noteId, {
    bool includeDeleted = false,
  }) async {
    final deletedClause = includeDeleted ? '' : 'AND deleted_at IS NULL';
    final rows = await db
        .customSelect(
          '''
          SELECT * FROM note_fragments
          WHERE note_id = ? $deletedClause
          ORDER BY order_index ASC, id ASC
          ''',
          variables: [Variable<String>(noteId)],
        )
        .get();
    return rows.map(_hydrateFragment).toList(growable: false);
  }

  Future<NoteFragment?> getFragmentById(
    String id, {
    bool includeDeleted = false,
  }) async {
    final deletedClause = includeDeleted ? '' : 'AND deleted_at IS NULL';
    final rows = await db
        .customSelect(
          'SELECT * FROM note_fragments WHERE id = ? $deletedClause LIMIT 1',
          variables: [Variable<String>(id)],
        )
        .get();
    if (rows.isEmpty) return null;
    return _hydrateFragment(rows.first);
  }

  Future<void> saveFragment(NoteFragment fragment) async {
    _validate(fragment);
    await _insertFragment(fragment);
  }

  /// Reemplaza todos los fragmentos de una nota de forma atómica.
  ///
  /// Útil para autosave y undo/redo, donde la lista completa es la fuente.
  Future<void> replaceFragments(
    String noteId,
    List<NoteFragment> fragments,
  ) async {
    await db.transaction(() async {
      await replaceFragmentsInTransaction(noteId, fragments);
    });
  }

  /// Variante sin transacción propia para componer operaciones atómicas.
  Future<void> replaceFragmentsInTransaction(
    String noteId,
    List<NoteFragment> fragments,
  ) async {
    for (final fragment in fragments) {
      _validate(fragment);
      if (fragment.noteId != noteId) {
        throw ArgumentError('El fragmento ${fragment.id} no pertenece a $noteId.');
      }
    }
    await db.customStatement(
      'DELETE FROM note_fragments WHERE note_id = ?',
      [noteId],
    );
    for (final fragment in fragments) {
      await _insertFragment(fragment);
    }
  }

  Future<bool> assignToField(
    String fragmentId,
    String? fieldKey, {
    DateTime? now,
  }) async {
    final ts = (now ?? DateTime.now()).toUtc().toIso8601String();
    final updated = await db.customUpdate(
      '''
      UPDATE note_fragments
      SET field_key = ?, revision = revision + 1, updated_at = ?
      WHERE id = ? AND deleted_at IS NULL
      ''',
      variables: [
        Variable<String>(fieldKey),
        Variable<String>(ts),
        Variable<String>(fragmentId),
      ],
    );
    return updated > 0;
  }

  Future<bool> clearField(String fragmentId, {DateTime? now}) =>
      assignToField(fragmentId, null, now: now);

  /// Reordena los fragmentos de una nota según [fragmentIds].
  Future<void> reorder(
    String noteId,
    List<String> fragmentIds, {
    DateTime? now,
  }) async {
    final ts = (now ?? DateTime.now()).toUtc().toIso8601String();
    await db.transaction(() async {
      for (var i = 0; i < fragmentIds.length; i++) {
        await db.customUpdate(
          '''
          UPDATE note_fragments
          SET order_index = ?, revision = revision + 1, updated_at = ?
          WHERE id = ? AND note_id = ? AND deleted_at IS NULL
          ''',
          variables: [
            Variable<int>(i),
            Variable<String>(ts),
            Variable<String>(fragmentIds[i]),
            Variable<String>(noteId),
          ],
        );
      }
    });
  }

  /// Fusiona fragmentos: los marca como borrados y guarda [merged].
  Future<void> merge(
    String noteId,
    List<String> fragmentIds,
    NoteFragment merged, {
    DateTime? now,
  }) async {
    _validate(merged);
    if (merged.noteId != noteId) {
      throw ArgumentError('El fragmento fusionado no pertenece a $noteId.');
    }
    final ts = (now ?? DateTime.now()).toUtc().toIso8601String();
    await db.transaction(() async {
      for (final id in fragmentIds) {
        await db.customUpdate(
          '''
          UPDATE note_fragments
          SET deleted_at = ?, revision = revision + 1, updated_at = ?
          WHERE id = ? AND note_id = ? AND deleted_at IS NULL
          ''',
          variables: [
            Variable<String>(ts),
            Variable<String>(ts),
            Variable<String>(id),
            Variable<String>(noteId),
          ],
        );
      }
      await _insertFragment(merged);
    });
  }

  /// Divide un fragmento: actualiza el original e inserta [second].
  Future<void> split(
    String noteId,
    String originalId,
    String firstText,
    int? firstEndOffset,
    NoteFragment second, {
    DateTime? now,
  }) async {
    _validate(second);
    if (second.noteId != noteId) {
      throw ArgumentError('El fragmento dividido no pertenece a $noteId.');
    }
    if (firstText.trim().isEmpty) {
      throw ArgumentError('La primera mitad del fragmento no puede estar vacía.');
    }
    final ts = (now ?? DateTime.now()).toUtc().toIso8601String();
    await db.transaction(() async {
      await db.customUpdate(
        '''
        UPDATE note_fragments
        SET text = ?, end_offset = ?, revision = revision + 1, updated_at = ?
        WHERE id = ? AND note_id = ? AND deleted_at IS NULL
        ''',
        variables: [
          Variable<String>(firstText),
          Variable<int>(firstEndOffset),
          Variable<String>(ts),
          Variable<String>(originalId),
          Variable<String>(noteId),
        ],
      );
      await _insertFragment(second);
    });
  }

  Future<bool> softDeleteFragment(String id, {DateTime? now}) async {
    final ts = (now ?? DateTime.now()).toUtc().toIso8601String();
    final updated = await db.customUpdate(
      '''
      UPDATE note_fragments
      SET deleted_at = ?, revision = revision + 1, updated_at = ?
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

  Future<bool> restoreFragment(String id, {DateTime? now}) async {
    final ts = (now ?? DateTime.now()).toUtc().toIso8601String();
    final updated = await db.customUpdate(
      '''
      UPDATE note_fragments
      SET deleted_at = NULL, revision = revision + 1, updated_at = ?
      WHERE id = ? AND deleted_at IS NOT NULL
      ''',
      variables: [Variable<String>(ts), Variable<String>(id)],
    );
    return updated > 0;
  }

  Future<int> countFragments(
    String noteId, {
    bool includeDeleted = false,
  }) async {
    final deletedClause = includeDeleted ? '' : 'AND deleted_at IS NULL';
    final row = await db
        .customSelect(
          'SELECT count(*) AS total FROM note_fragments WHERE note_id = ? $deletedClause',
          variables: [Variable<String>(noteId)],
        )
        .getSingle();
    return row.read<int>('total');
  }

  Future<void> _insertFragment(NoteFragment fragment) async {
    await db.customStatement(
      '''
      INSERT INTO note_fragments (
        id, note_id, text, start_offset, end_offset, source, confidence,
        field_key, bbox_json, page, order_index, revision, deleted_at,
        created_at, updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        note_id = excluded.note_id,
        text = excluded.text,
        start_offset = excluded.start_offset,
        end_offset = excluded.end_offset,
        source = excluded.source,
        confidence = excluded.confidence,
        field_key = excluded.field_key,
        bbox_json = excluded.bbox_json,
        page = excluded.page,
        order_index = excluded.order_index,
        revision = excluded.revision,
        deleted_at = excluded.deleted_at,
        updated_at = excluded.updated_at
      ''',
      [
        fragment.id,
        fragment.noteId,
        fragment.text,
        fragment.startOffset,
        fragment.endOffset,
        fragment.source.wireName,
        fragment.confidence,
        fragment.fieldKey,
        fragment.bbox == null ? null : jsonEncode(fragment.bbox!.toJson()),
        fragment.page,
        fragment.orderIndex,
        fragment.revision,
        fragment.deletedAt?.toUtc().toIso8601String(),
        fragment.createdAt.toUtc().toIso8601String(),
        fragment.updatedAt.toUtc().toIso8601String(),
      ],
    );
  }

  NoteFragment _hydrateFragment(QueryRow row) {
    final source = NoteFragmentSource.tryParse(row.read<String>('source')) ??
        NoteFragmentSource.manual;
    final bboxRaw = row.readNullable<String>('bbox_json');
    final deletedRaw = row.readNullable<String>('deleted_at');
    return NoteFragment(
      id: row.read<String>('id'),
      noteId: row.read<String>('note_id'),
      text: row.read<String>('text'),
      startOffset: row.readNullable<int>('start_offset'),
      endOffset: row.readNullable<int>('end_offset'),
      source: source,
      confidence: row.readNullable<double>('confidence'),
      fieldKey: row.readNullable<String>('field_key'),
      bbox: bboxRaw == null
          ? null
          : NormalizedBBox.fromJson(
              Map<String, dynamic>.from(jsonDecode(bboxRaw) as Map),
            ),
      page: row.readNullable<int>('page'),
      orderIndex: row.read<int>('order_index'),
      revision: row.read<int>('revision'),
      deletedAt: deletedRaw == null ? null : DateTime.parse(deletedRaw).toUtc(),
      createdAt: DateTime.parse(row.read<String>('created_at')).toUtc(),
      updatedAt: DateTime.parse(row.read<String>('updated_at')).toUtc(),
    );
  }

  void _validate(NoteFragment fragment) {
    if (fragment.id.trim().isEmpty) {
      throw ArgumentError('El id del fragmento es obligatorio.');
    }
    if (fragment.noteId.trim().isEmpty) {
      throw ArgumentError('El note_id del fragmento es obligatorio.');
    }
    if (fragment.text.trim().isEmpty) {
      throw ArgumentError('El texto del fragmento no puede estar vacío.');
    }
    if (fragment.orderIndex < 0) {
      throw ArgumentError('order_index debe ser >= 0.');
    }
    if (fragment.page != null && fragment.page! < 1) {
      throw ArgumentError('page debe ser >= 1.');
    }
    if (fragment.confidence != null &&
        (fragment.confidence! < 0 || fragment.confidence! > 1)) {
      throw ArgumentError('confidence debe estar entre 0 y 1.');
    }
    if (fragment.bbox != null && !fragment.bbox!.isValid) {
      throw ArgumentError('bbox debe estar normalizado 0..1.');
    }
  }
}
