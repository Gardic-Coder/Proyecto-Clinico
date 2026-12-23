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
import 'web_encrypted_cache.dart';

/// Implementación web de [ClinicalStorage] respaldada por caché cifrada
/// descartable ([EncryptedWebCacheStore]) y nube ZK como fuente de verdad (#250).
class WebClinicalStorage implements ClinicalStorage {
  WebClinicalStorage({
    this.encryptedCache,
    this.onWipeWebCache,
    this.onPurgeCloudBlobs,
  });

  final EncryptedWebCacheStore? encryptedCache;
  final Future<void> Function()? onWipeWebCache;
  final Future<void> Function()? onPurgeCloudBlobs;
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
    try {
      await encryptedCache?.clearOnLogout();
    } catch (_) {}
    try {
      await onWipeWebCache?.call();
    } catch (_) {}
    try {
      await onPurgeCloudBlobs?.call();
    } catch (_) {}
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

/// Medición de cuota y limpieza de la caché cifrada descartable en PWA (#250).
class WebStorageUsage implements StorageUsage {
  const WebStorageUsage({this.encryptedCache});

  final EncryptedWebCacheStore? encryptedCache;

  @override
  Future<StorageUsageSnapshot> inspect() async {
    final cache = encryptedCache;
    if (cache == null) {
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
    final quota = await cache.inspectQuota();
    return StorageUsageSnapshot(
      databaseBytes: 0,
      cacheBytes: quota.usedBytes,
      modelsBytes: 0,
      activeNotesCount: quota.cachedBlobCount,
      customTemplatesCount: 0,
      customCalculatorsCount: 0,
      isDatabaseEncrypted: true,
      hasDatabaseFile: false,
      measuredAt: DateTime.now(),
    );
  }

  @override
  Future<int> clearTemporaryCache() async {
    final cache = encryptedCache;
    if (cache == null) return 0;
    return cache.clearDiscardableCache();
  }
}

/// Implementación web de [TempFileCleaner] sin dependencias de `dart:io`.
///
/// Limpia los buffers efímeros en memoria (p. ej. mappings PII) y permite
/// registrar hooks de limpieza de caché web (CacheStorage / IndexedDB / OPFS)
/// que se ejecutan en arranque y al cerrar sesión (#32, #250).
class WebTempFileCleaner implements TempFileCleaner {
  WebTempFileCleaner({
    this.onClearWebCache,
  });

  final Future<int> Function()? onClearWebCache;
  final Set<VoidCallback> _bufferCleaners = <VoidCallback>{};

  @override
  Future<TempCleanupReport> cleanOnStartup() async {
    final freed = await _runWebCacheHook();
    return TempCleanupReport(
      bytesFreed: freed,
      completedAt: DateTime.now(),
    );
  }

  @override
  Future<TempCleanupReport> cleanOnLogout() async {
    final freed = await _runWebCacheHook();
    final cleared = clearEphemeralBuffers();
    return TempCleanupReport(
      bytesFreed: freed,
      buffersCleared: cleared,
      completedAt: DateTime.now(),
    );
  }

  @override
  Future<TempCleanupReport> cleanFlowArtifacts(Iterable<String> paths) async =>
      TempCleanupReport(completedAt: DateTime.now());

  @override
  Future<bool> deleteTempFile(String path) async => false;

  @override
  void registerEphemeralBufferCleaner(VoidCallback cleaner) {
    _bufferCleaners.add(cleaner);
  }

  @override
  void unregisterEphemeralBufferCleaner(VoidCallback cleaner) {
    _bufferCleaners.remove(cleaner);
  }

  @override
  int clearEphemeralBuffers() {
    var count = 0;
    for (final cleaner in List<VoidCallback>.of(_bufferCleaners)) {
      try {
        cleaner();
        count++;
      } catch (_) {}
    }
    return count;
  }

  Future<int> _runWebCacheHook() async {
    final hook = onClearWebCache;
    if (hook == null) return 0;
    try {
      return await hook();
    } catch (_) {
      return 0;
    }
  }
}
