/// Almacenamiento web (PWA).
///
/// No importa Drift, `sqlite3`, `dart:ffi`, `path_provider` ni
/// `flutter_secure_storage`. Hasta que #250/#253 conecten IndexedDB/OPFS y la
/// nube ZK, la app web arranca sin datos locales y en modo solo nube.
library;

import 'package:flutter/foundation.dart';

import '../../calculators/registry/calculator_registry.dart';
import '../../templates/models/template_models.dart';
import '../../templates/registry/template_registry.dart';
import '../storage/clinical_storage.dart';

/// Implementación que mantiene la UI funcional sin persistencia local.
class WebClinicalStorage implements ClinicalStorage {
  StorageStatus _status = StorageStatus.uninitialized;

  @override
  StorageStatus get status => _status;

  @override
  String? get errorMessage => null;

  @override
  bool get isReady => _status == StorageStatus.ready;

  @override
  bool get hasDecryptionError => false;

  @override
  String? get databaseFilePath => null;

  @override
  NoteRepository? get noteRepository => null;

  @override
  NoteDraftStore? get noteDraftStore => null;

  @override
  TemplateRegistry? get templateRegistry => null;

  @override
  CalculatorRegistry? get calculatorRegistry => null;

  @override
  PatientRepository? get patientRepository => null;

  @override
  EncounterRepository? get encounterRepository => null;

  @override
  Future<TemplateVersion?> getTemplateVersion(
    String templateId,
    int version,
  ) async =>
      null;

  @override
  Future<void> initialize() async {
    _status = StorageStatus.ready;
  }

  @override
  Future<void> close() async {
    _status = StorageStatus.uninitialized;
  }

  @override
  Future<void> wipeAllLocalData({bool reinitialize = false}) async {
    _status = StorageStatus.uninitialized;
    if (reinitialize) {
      await initialize();
    }
  }

  @override
  void dispose() {}

  // La UI observa el almacenamiento como `Listenable`. En web no hay datos
  // persistentes todavía, pero se mantiene la superficie para no ramificar UI.
  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

/// En web no existe todavía medición de cuota de IndexedDB/OPFS (#250).
class WebStorageUsage implements StorageUsage {
  const WebStorageUsage();

  @override
  Future<StorageUsageSnapshot> inspect() async {
    return StorageUsageSnapshot(
      databaseBytes: 0,
      cacheBytes: 0,
      modelsBytes: 0,
      activeNotesCount: 0,
      customTemplatesCount: 0,
      customCalculatorsCount: 0,
      isDatabaseEncrypted: false,
      hasDatabaseFile: false,
      measuredAt: DateTime.now(),
    );
  }

  @override
  Future<int> clearTemporaryCache() async => 0;
}
