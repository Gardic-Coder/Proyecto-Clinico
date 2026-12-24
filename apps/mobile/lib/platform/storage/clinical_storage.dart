import 'package:flutter/foundation.dart';

import '../../calculators/registry/calculator_registry.dart';
import '../../patients/models/encounter.dart';
import '../../patients/models/patient.dart';
import '../../templates/models/note_fragment.dart';
import '../../templates/models/note_models.dart';
import '../../templates/models/template_models.dart';
import '../../templates/registry/template_registry.dart';

export 'temp_file_cleaner.dart';

/// Estado del ciclo de vida del almacenamiento clínico local cifrado.
enum StorageStatus {
  uninitialized,
  initializing,
  ready,

  /// Fallo de descifrado o pérdida/corrupción de la clave con una BD existente
  /// en disco. Nunca se borran los archivos automáticamente (ADR 0005 §2.4.3).
  decryptionError,
  error,
}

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

/// Copia temporal cifrada de edición de una nota clínica (slot único).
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
  /// copia existente.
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

/// Contrato de persistencia de notas que consume la UI compartida.
///
/// No expone Drift, SQLCipher ni `dart:io`: la implementación nativa vive en
/// `lib/storage` y la PWA puede inyectar una implementación alternativa.
abstract interface class NoteRepository {
  Future<void> saveNote(Note note);

  Future<void> saveNoteWithFragments(
    Note note,
    List<NoteFragment> fragments,
  );

  Future<Note?> getNoteById(String id, {bool includeDeleted = false});

  Future<NoteWithFragments?> getNoteWithFragments(
    String id, {
    bool includeDeleted = false,
  });

  Future<List<Note>> listNotes({
    bool includeDeleted = false,
    NoteStatus? status,
    String? templateId,
    String? patientId,
    NoteSortOrder sortOrder = NoteSortOrder.updatedDesc,
    int? limit,
    int? offset,
  });

  Future<List<Note>> searchNotes(String query, {int limit = 50});

  Future<bool> softDeleteNote(String id, {DateTime? now});

  Future<bool> restoreNote(String id, {DateTime? now});
}

/// Contrato del slot único de autoguardado.
abstract interface class NoteDraftStore {
  Future<NoteAutosaveDraft?> loadDraft();

  Future<bool> hasDraft();

  Future<void> saveDraft(NoteAutosaveDraft draft);

  Future<void> clearDraft();

  Future<void> commitNoteAndClearDraft(
    Note note,
    NoteRepository noteRepository,
  );
}

/// Contrato de lectura/escritura de pacientes que consume la UI compartida.
abstract interface class PatientRepository {
  Future<Patient?> getPatientById(String id, {bool includeDeleted = false});

  Future<List<Patient>> listPatients({
    bool includeDeleted = false,
    bool includePlaceholder = true,
    int? limit,
    int? offset,
  });

  Future<List<Patient>> searchPatients(
    String query, {
    int limit = 50,
    bool includePlaceholder = true,
  });

  Future<void> savePatient(Patient patient);
}

/// Contrato de lectura de encuentros por paciente.
abstract interface class EncounterRepository {
  Future<List<Encounter>> listEncountersByPatient(
    String patientId, {
    bool includeDeleted = false,
    int? limit,
    int? offset,
  });
}

/// Almacenamiento clínico que consume la UI.
///
/// La implementación nativa envuelve `LocalStorageController`; la web devuelve
/// un stub sin Drift hasta que #250 conecte IndexedDB/OPFS y la nube ZK.
abstract class ClinicalStorage implements Listenable {
  StorageStatus get status;
  String? get errorMessage;
  bool get isReady;
  bool get hasDecryptionError;

  /// Ruta del archivo de BD en nativo; `null` en web.
  String? get databaseFilePath;

  NoteRepository? get noteRepository;
  NoteDraftStore? get noteDraftStore;
  TemplateRegistry? get templateRegistry;
  CalculatorRegistry? get calculatorRegistry;
  PatientRepository? get patientRepository;
  EncounterRepository? get encounterRepository;

  /// Versión histórica exacta de una plantilla referenciada por una nota.
  Future<TemplateVersion?> getTemplateVersion(String templateId, int version);

  Future<void> initialize();
  Future<void> close();

  Future<void> wipeAllLocalData({bool reinitialize = false});

  /// Libera recursos del backend (solo si la instancia es propia).
  void dispose();
}

/// Instantánea del almacenamiento local ocupado por MedNexo.
class StorageUsageSnapshot {
  const StorageUsageSnapshot({
    required this.databaseBytes,
    required this.cacheBytes,
    required this.modelsBytes,
    required this.activeNotesCount,
    required this.customTemplatesCount,
    required this.customCalculatorsCount,
    required this.isDatabaseEncrypted,
    required this.hasDatabaseFile,
    required this.measuredAt,
  });

  final int databaseBytes;
  final int cacheBytes;
  final int modelsBytes;
  final int activeNotesCount;
  final int customTemplatesCount;
  final int customCalculatorsCount;
  final bool isDatabaseEncrypted;
  final bool hasDatabaseFile;
  final DateTime measuredAt;

  int get totalBytes => databaseBytes + cacheBytes + modelsBytes;
}

/// Contrato para medir y limpiar el almacenamiento local.
abstract interface class StorageUsage {
  Future<StorageUsageSnapshot> inspect();

  Future<int> clearTemporaryCache();
}

/// Formatea un tamaño en bytes a una cadena legible (`0 B`, `14.2 KB`, `3.5 MB`).
String formatStorageBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB'];
  var value = bytes.toDouble();
  var unitIndex = 0;
  while (value >= 1024 && unitIndex < units.length - 1) {
    value /= 1024;
    unitIndex++;
  }
  if (unitIndex == 0) {
    return '$bytes B';
  }
  final decimals = value >= 10 ? 1 : 2;
  return '${value.toStringAsFixed(decimals)} ${units[unitIndex]}';
}
