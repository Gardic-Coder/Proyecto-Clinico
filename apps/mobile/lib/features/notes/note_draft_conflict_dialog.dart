import 'package:flutter/material.dart';

import '../../storage/local_storage_controller.dart';
import '../../storage/uuid_v7.dart';
import '../../templates/models/note_models.dart';
import 'note_field_widgets.dart';

/// Resolución del conflicto cuando el usuario intenta crear o abrir otra nota
/// mientras ya existe una copia temporal de autoguardado pendiente (#20).
enum PendingDraftResolution {
  /// No hay conflicto (o se resolvió guardando/descartando la copia previa):
  /// continuar abriendo la nota solicitada.
  proceed,

  /// Abrir/reanudar la copia temporal pendiente existente.
  resumePending,

  /// El usuario canceló el diálogo; no navegar.
  cancelled,
}

/// Verifica si existe una copia temporal pendiente en [storage.noteDraftStore]
/// antes de abrir o crear una nota distinta (`targetNoteId`).
///
/// - Si no hay copia pendiente → [PendingDraftResolution.proceed].
/// - Si la copia pendiente pertenece a la misma nota (`targetNoteId`) →
///   [PendingDraftResolution.resumePending] para reanudar sin perder cambios.
/// - Si pertenece a otra nota o a una nueva nota → muestra un diálogo para
///   continuar la edición pendiente, guardarla como borrador o descartarla.
Future<PendingDraftResolution> resolvePendingDraftConflict(
  BuildContext context, {
  required LocalStorageController storage,
  String? targetNoteId,
}) async {
  final draftStore = storage.noteDraftStore;
  final noteRepo = storage.noteRepository;
  if (draftStore == null || noteRepo == null) {
    return PendingDraftResolution.proceed;
  }

  final pending = await draftStore.loadDraft();
  if (pending == null) {
    return PendingDraftResolution.proceed;
  }

  if (targetNoteId != null &&
      targetNoteId.isNotEmpty &&
      pending.sourceNoteId == targetNoteId) {
    return PendingDraftResolution.resumePending;
  }

  if (!context.mounted) return PendingDraftResolution.cancelled;

  final displayTitle =
      pending.title.trim().isEmpty ? 'Nota sin título' : pending.title.trim();
  final updatedText = formatClinicalTimestamp(pending.updatedAt);

  final choice = await showDialog<_ConflictChoice>(
    context: context,
    builder: (dialogContext) {
      final scheme = Theme.of(dialogContext).colorScheme;
      return AlertDialog(
        title: const Text('Edición pendiente sin guardar'),
        content: Text(
          'Tienes cambios autoguardados en «$displayTitle» ($updatedText). '
          'Solo se conserva una copia temporal a la vez.\n\n'
          '¿Qué deseas hacer antes de continuar?',
        ),
        actions: [
          TextButton(
            key: const ValueKey('draft_conflict_discard'),
            style: TextButton.styleFrom(foregroundColor: scheme.error),
            onPressed: () =>
                Navigator.of(dialogContext).pop(_ConflictChoice.discard),
            child: const Text('Descartar pendiente'),
          ),
          TextButton(
            key: const ValueKey('draft_conflict_save_as_draft'),
            onPressed: () =>
                Navigator.of(dialogContext).pop(_ConflictChoice.saveAsDraft),
            child: const Text('Guardar como borrador'),
          ),
          FilledButton(
            key: const ValueKey('draft_conflict_resume'),
            onPressed: () =>
                Navigator.of(dialogContext).pop(_ConflictChoice.resume),
            child: const Text('Continuar pendiente'),
          ),
        ],
      );
    },
  );

  switch (choice) {
    case null:
      return PendingDraftResolution.cancelled;
    case _ConflictChoice.resume:
      return PendingDraftResolution.resumePending;
    case _ConflictChoice.discard:
      await draftStore.clearDraft();
      return PendingDraftResolution.proceed;
    case _ConflictChoice.saveAsDraft:
      final now = DateTime.now().toUtc();
      Note? existing;
      if (pending.sourceNoteId != null && pending.sourceNoteId!.isNotEmpty) {
        existing = await noteRepo.getNoteById(pending.sourceNoteId!);
      }
      final fallbackTitle = pending.title.trim().isNotEmpty
          ? pending.title.trim()
          : 'Borrador — ${formatClinicalTimestamp(now, includeTime: false)}';
      final noteToSave = Note(
        id: existing?.id ?? UuidV7.generate(),
        patientId: pending.patientId,
        encounterId: pending.encounterId,
        templateId: pending.templateId,
        templateVersion: pending.templateVersion,
        contractVersion: pending.contractVersion,
        title: fallbackTitle,
        status: NoteStatus.draft,
        values: pending.values,
        createdAt: existing?.createdAt ?? now,
        updatedAt: now,
      );
      await draftStore.commitNoteAndClearDraft(noteToSave, noteRepo);
      return PendingDraftResolution.proceed;
  }
}

enum _ConflictChoice { resume, saveAsDraft, discard }
