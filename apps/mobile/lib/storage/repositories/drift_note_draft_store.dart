import 'dart:convert';

import 'package:drift/drift.dart';

import '../../patients/models/patient.dart';
import '../../templates/models/note_fragment.dart';
import '../../templates/models/note_models.dart';
import '../mednexo_database.dart';
import 'drift_note_repository.dart';

/// Copia temporal cifrada de edición de una nota clínica (slot único `id = 1`).
///
/// Permite autoguardar cualquier creación o edición (borrador o nota finalizada)
/// sin sobrescribir silenciosamente la nota original hasta que el usuario pulse
/// **Guardar**.
class NoteAutosaveDraft {
  const NoteAutosaveDraft({
    this.sourceNoteId,
    this.patientId = kPlaceholderPatientId,
    this.encounterId,
    required this.templateId,
    required this.templateVersion,
    required this.title,
    required this.status,
    required this.values,
    this.fragments,
    required this.updatedAt,
    this.contractVersion = kNoteContractVersion,
  });

  /// ID de la nota original si se está editando una nota existente; `null` si
  /// corresponde a una nota nueva aún no guardada.
  final String? sourceNoteId;
  final String patientId;
  final String? encounterId;
  final String templateId;
  final int templateVersion;
  final int contractVersion;
  final String title;
  final NoteStatus status;
  final List<NoteFieldValue> values;

  /// `null` significa “no gestionado por este llamador”; el store preserva la
  /// copia existente en `fragments_json`.
  final List<NoteFragment>? fragments;
  final DateTime updatedAt;

  bool get isEditingExistingNote =>
      sourceNoteId != null && sourceNoteId!.trim().isNotEmpty;

  NoteFieldValue? valueByKey(String fieldKey) {
    for (final item in values) {
      if (item.fieldKey == fieldKey) return item;
    }
    return null;
  }
}

/// Repositorio cifrado del slot único de autoguardado (`note_autosave_draft`)
/// sobre [MedNexoDatabase] (`Drift` + SQLCipher v4).
class DriftNoteDraftStore {
  DriftNoteDraftStore(this.db);

  static const int _singletonSlotId = 1;

  final MedNexoDatabase db;

  /// Devuelve la copia temporal activa o `null` si no existe ninguna pendiente.
  Future<NoteAutosaveDraft?> loadDraft() async {
    final rows = await db
        .customSelect(
          'SELECT * FROM note_autosave_draft WHERE id = ? LIMIT 1',
          variables: const [Variable<int>(_singletonSlotId)],
        )
        .get();
    if (rows.isEmpty) return null;

    final row = rows.first;
    final rawValues = jsonDecode(row.read<String>('values_json'));
    final values = rawValues is List
        ? rawValues
            .map(
              (e) => NoteFieldValue.fromJson(
                Map<String, dynamic>.from(e as Map),
              ),
            )
            .toList(growable: false)
        : const <NoteFieldValue>[];

    final rawFragments = row.readNullable<String>('fragments_json');
    final fragments = rawFragments == null
        ? null
        : (jsonDecode(rawFragments) as List<dynamic>)
            .map(
              (e) => NoteFragment.fromJson(
                Map<String, dynamic>.from(e as Map),
              ),
            )
            .toList(growable: false);

    return NoteAutosaveDraft(
      sourceNoteId: row.readNullable<String>('source_note_id'),
      patientId: row.readNullable<String>('patient_id') ?? kPlaceholderPatientId,
      encounterId: row.readNullable<String>('encounter_id'),
      templateId: row.read<String>('template_id'),
      templateVersion: row.read<int>('template_version'),
      contractVersion: row.read<int>('contract_version'),
      title: row.read<String>('title'),
      status: NoteStatus.tryParse(row.read<String>('status')) ??
          NoteStatus.draft,
      values: values,
      fragments: fragments,
      updatedAt: DateTime.parse(row.read<String>('updated_at')).toUtc(),
    );
  }

  /// Indica si existe una copia temporal pendiente sin guardar.
  Future<bool> hasDraft() async {
    final row = await db
        .customSelect(
          'SELECT COUNT(*) AS cnt FROM note_autosave_draft WHERE id = ?',
          variables: const [Variable<int>(_singletonSlotId)],
        )
        .getSingle();
    return row.read<int>('cnt') > 0;
  }

  /// Guarda o reemplaza la copia temporal en el slot único (`id = 1`).
  Future<void> saveDraft(NoteAutosaveDraft draft) async {
    final valuesJson = jsonEncode(
      draft.values.map((v) => v.toJson()).toList(growable: false),
    );
    await db.customStatement(
      '''
      INSERT INTO note_autosave_draft (
        id,
        source_note_id,
        patient_id,
        encounter_id,
        template_id,
        template_version,
        contract_version,
        title,
        status,
        values_json,
        fragments_json,
        updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        source_note_id = excluded.source_note_id,
        patient_id = excluded.patient_id,
        encounter_id = excluded.encounter_id,
        template_id = excluded.template_id,
        template_version = excluded.template_version,
        contract_version = excluded.contract_version,
        title = excluded.title,
        status = excluded.status,
        values_json = excluded.values_json,
        fragments_json = COALESCE(
          excluded.fragments_json,
          note_autosave_draft.fragments_json
        ),
        updated_at = excluded.updated_at
      ''',
      [
        _singletonSlotId,
        draft.sourceNoteId,
        draft.patientId,
        draft.encounterId,
        draft.templateId,
        draft.templateVersion,
        draft.contractVersion,
        draft.title,
        draft.status.wireName,
        valuesJson,
        draft.fragments == null
            ? null
            : jsonEncode(
                draft.fragments!.map((f) => f.toJson()).toList(growable: false),
              ),
        draft.updatedAt.toUtc().toIso8601String(),
      ],
    );
  }

  /// Elimina la copia temporal sin modificar la nota original.
  Future<void> clearDraft() async {
    await db.customStatement(
      'DELETE FROM note_autosave_draft WHERE id = ?',
      const [_singletonSlotId],
    );
  }

  /// Guarda [note] en [noteRepository] (creando o reemplazando la versión previa)
  /// y elimina la copia temporal en una única transacción atómica.
  Future<void> commitNoteAndClearDraft(
    Note note,
    DriftNoteRepository noteRepository,
  ) async {
    final draft = await loadDraft();
    final fragments = draft?.fragments;
    await db.transaction(() async {
      if (fragments != null && fragments.isNotEmpty) {
        await noteRepository.saveNoteWithFragments(note, fragments);
      } else {
        await noteRepository.saveNote(note);
      }
      await clearDraft();
    });
  }
}
