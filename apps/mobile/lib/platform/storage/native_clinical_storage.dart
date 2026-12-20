/// Implementaciones de almacenamiento nativo (Android/iOS).
///
/// Este archivo importa Drift, `dart:io` y `path_provider`, por lo que nunca se
/// incluye en el grafo web: la fábrica lo selecciona con una importación
/// condicional.
library;

import 'package:flutter/foundation.dart';

import '../../calculators/registry/calculator_registry.dart';
import '../../storage/local_storage_controller.dart';
import '../../storage/storage_usage_service.dart' as usage;
import '../../templates/models/template_models.dart';
import '../../templates/registry/template_registry.dart';
import 'clinical_storage.dart';

/// Adapta el controlador Drift/SQLCipher existente al contrato de UI.
class NativeClinicalStorage implements ClinicalStorage {
  NativeClinicalStorage({LocalStorageController? controller})
      : _controller = controller ?? LocalStorageController(),
        _ownsController = controller == null;

  final LocalStorageController _controller;
  final bool _ownsController;

  LocalStorageController get controller => _controller;

  @override
  StorageStatus get status => _controller.status;

  @override
  String? get errorMessage => _controller.errorMessage;

  @override
  bool get isReady => _controller.isReady;

  @override
  bool get hasDecryptionError => _controller.hasDecryptionError;

  @override
  String? get databaseFilePath => _controller.databaseFile?.path;

  @override
  NoteRepository? get noteRepository => _controller.noteRepository;

  @override
  NoteDraftStore? get noteDraftStore => _controller.noteDraftStore;

  @override
  TemplateRegistry? get templateRegistry => _controller.templateRegistry;

  @override
  CalculatorRegistry? get calculatorRegistry => _controller.calculatorRegistry;

  @override
  PatientRepository? get patientRepository => _controller.patientRepository;

  @override
  EncounterRepository? get encounterRepository =>
      _controller.encounterRepository;

  @override
  Future<TemplateVersion?> getTemplateVersion(
    String templateId,
    int version,
  ) =>
      _controller.getTemplateVersion(templateId, version);

  @override
  Future<void> initialize() => _controller.initialize();

  @override
  Future<void> close() => _controller.close();

  @override
  Future<void> wipeAllLocalData({bool reinitialize = false}) =>
      _controller.wipeAllLocalData(reinitialize: reinitialize);

  @override
  void dispose() {
    if (_ownsController) {
      _controller.dispose();
    }
  }

  @override
  void addListener(VoidCallback listener) => _controller.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      _controller.removeListener(listener);
}

/// Medición de almacenamiento sobre el sistema de archivos nativo.
class NativeStorageUsage implements StorageUsage {
  NativeStorageUsage(this._clinicalStorage);

  final ClinicalStorage? _clinicalStorage;

  @override
  Future<StorageUsageSnapshot> inspect() async {
    final controller = _controller;
    final service = usage.StorageUsageService(storageController: controller);
    final snapshot = await service.inspect();
    return StorageUsageSnapshot(
      databaseBytes: snapshot.databaseBytes,
      cacheBytes: snapshot.cacheBytes,
      modelsBytes: snapshot.modelsBytes,
      activeNotesCount: snapshot.activeNotesCount,
      customTemplatesCount: snapshot.customTemplatesCount,
      customCalculatorsCount: snapshot.customCalculatorsCount,
      isDatabaseEncrypted: snapshot.isDatabaseEncrypted,
      hasDatabaseFile: snapshot.hasDatabaseFile,
      measuredAt: snapshot.measuredAt,
    );
  }

  @override
  Future<int> clearTemporaryCache() {
    final controller = _controller;
    return usage.StorageUsageService(storageController: controller)
        .clearTemporaryCache();
  }

  LocalStorageController? get _controller =>
      _clinicalStorage is NativeClinicalStorage
          ? _clinicalStorage.controller
          : null;
}
