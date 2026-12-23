import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../platform/secure/secure_store.dart';
import '../platform/storage/temp_file_cleaner.dart';
import '../security/zk_key_store.dart';
import 'dek_manager.dart';
import 'temp_file_cleaner.dart';

/// Resultado individual de un paso de borrado total (#40).
class WipeStepResult {
  const WipeStepResult({
    required this.step,
    required this.succeeded,
    this.error,
  });

  final String step;
  final bool succeeded;
  final String? error;
}

/// Informe detallado del borrado total de datos del usuario (*crypto-shredding*
/// + purga de BD, modelos ONNX/DLC/RAG/CIE-10, documentos importados,
/// temporales, licencias locales, claves ZK y opcionalmente blobs en nube).
class UserDataWipeReport {
  const UserDataWipeReport({
    required this.steps,
    required this.completedAt,
  });

  final List<WipeStepResult> steps;
  final DateTime completedAt;

  bool get isComplete => steps.every((s) => s.succeeded);

  List<WipeStepResult> get failedSteps =>
      steps.where((s) => !s.succeeded).toList(growable: false);

  bool stepSucceeded(String stepName) {
    for (final s in steps) {
      if (s.step == stepName) return s.succeeded;
    }
    return false;
  }
}

/// Servicio orquestador de borrado total de datos del usuario (#40).
///
/// Diseñado con tolerancia a fallos a mitad de ejecución: cada fase se ejecuta
/// de forma independiente para garantizar que un error puntual (p. ej. archivo
/// bloqueado o fallo de red en la nube) nunca impida destruir la DEK, las
/// claves ZK, los modelos descargados ni los archivos temporales.
class UserDataWipeService {
  UserDataWipeService({
    required this.secureStore,
    Future<Directory> Function()? supportDirectoryProvider,
    Future<Directory> Function()? documentsDirectoryProvider,
    Future<Directory> Function()? cacheDirectoryProvider,
    TempFileCleaner? tempFileCleaner,
    this.databaseFileName = 'mednexo_clinical.db',
  })  : _supportDirectoryProvider =
            supportDirectoryProvider ?? getApplicationSupportDirectory,
        _documentsDirectoryProvider =
            documentsDirectoryProvider ?? getApplicationDocumentsDirectory,
        _cacheDirectoryProvider =
            cacheDirectoryProvider ?? getTemporaryDirectory,
        _tempFileCleaner = tempFileCleaner ??
            NativeTempFileCleaner(
              cacheDirectoryProvider: cacheDirectoryProvider,
              documentsDirectoryProvider: documentsDirectoryProvider,
            );

  static const String stepDatabase = 'database_files';
  static const String stepDek = 'dek_crypto_shred';
  static const String stepZkAndLicenses = 'zk_keys_and_licenses';
  static const String stepModelsAndDlc = 'models_dlc_rag_cie10';
  static const String stepImportedDocs = 'imported_and_exported_docs';
  static const String stepTempAndBuffers = 'temps_and_pii_buffers';
  static const String stepPreferences = 'local_preferences';
  static const String stepCloudBlobs = 'cloud_blobs_purge';

  static const List<String> _knownSecretKeys = <String>[
    'mednexo.dlc.license',
    'mednexo.dlc.license_token',
    'mednexo.zk.recovery_wrapped_mk',
    'mednexo.zk.key_version',
    'mednexo.zk.envelope.v1.local',
  ];

  static const List<String> _clinicalPrefPrefixes = <String>[
    'mednexo.dlc.',
    'mednexo.license.',
    'mednexo.calculators.favorites',
    'mednexo.calculators.recent',
    'mednexo.search.recent',
    'mednexo.notes.',
    'mednexo.templates.',
    'mednexo.patients.',
    'mednexo.sync.',
    'mednexo.zk.',
  ];

  static const Set<String> _documentExtensions = <String>{
    '.pdf',
    '.docx',
    '.doc',
    '.mnx',
    '.wav',
    '.m4a',
    '.mp3',
    '.jpg',
    '.jpeg',
    '.png',
  };

  final SecureKeyValueStore secureStore;
  final Future<Directory> Function() _supportDirectoryProvider;
  final Future<Directory> Function() _documentsDirectoryProvider;
  final Future<Directory> Function() _cacheDirectoryProvider;
  final TempFileCleaner _tempFileCleaner;
  final String databaseFileName;

  /// Ejecuta todas las fases de borrado total en orden seguro y devuelve un
  /// [UserDataWipeReport] verificable.
  Future<UserDataWipeReport> wipeAll({
    Future<void> Function()? closeDatabase,
    String? userId,
    Iterable<String> extraSecretKeys = const <String>[],
    Future<void> Function()? onPurgeCloudBlobs,
    bool clearPreferences = true,
  }) async {
    final results = <WipeStepResult>[];

    // 1. Cerrar BD y borrar .db, -wal, -shm y backups de migración.
    results.add(
      await _runStep(stepDatabase, () async {
        if (closeDatabase != null) {
          await closeDatabase();
        }
        final supportDir = await _supportDirectoryProvider();
        if (!await supportDir.exists()) return;
        final basePath = p.join(supportDir.path, databaseFileName);
        for (final path in [basePath, '$basePath-wal', '$basePath-shm']) {
          final file = File(path);
          if (await file.exists()) {
            await file.delete();
          }
        }
        // Elimina copias de seguridad pre-migración y backups locales en support.
        await for (final entity in supportDir.list(followLinks: false)) {
          final name = p.basename(entity.path).toLowerCase();
          final isDbBackup = name.startsWith(databaseFileName.toLowerCase()) ||
              name.endsWith('.bak') ||
              name.endsWith('.db') ||
              name.endsWith('.db-wal') ||
              name.endsWith('.db-shm') ||
              name.endsWith('.mnx');
          if (isDbBackup) {
            await _deleteEntity(entity);
          }
        }
      }),
    );

    // 2. Destruir DEK local (crypto-shredding, ADR 0005 §2.4.4).
    results.add(
      await _runStep(stepDek, () async {
        final dekManager = DekManager(secureStore: secureStore);
        await dekManager.destroyDek();
      }),
    );

    // 3. Destruir claves ZK envueltas, licencias locales y secretos extra.
    results.add(
      await _runStep(stepZkAndLicenses, () async {
        if (userId != null && userId.trim().isNotEmpty) {
          final zkStore = SecureZkKeyStore(secureStore: secureStore);
          await zkStore.delete(userId.trim());
        }
        for (final key in {..._knownSecretKeys, ...extraSecretKeys}) {
          await secureStore.delete(key);
        }
      }),
    );

    // 4. Eliminar modelos ONNX, Whisper, RAG ligero y catálogo CIE-10.
    results.add(
      await _runStep(stepModelsAndDlc, () async {
        final docsDir = await _documentsDirectoryProvider();
        if (!await docsDir.exists()) return;
        for (final folder in const ['models', 'dlc', 'rag', 'cie10']) {
          final dir = Directory(p.join(docsDir.path, folder));
          if (await dir.exists()) {
            await dir.delete(recursive: true);
          }
        }
      }),
    );

    // 5. Eliminar documentos importados, exportados y backups locales.
    results.add(
      await _runStep(stepImportedDocs, () async {
        final docsDir = await _documentsDirectoryProvider();
        if (await docsDir.exists()) {
          for (final folder in const ['imports', 'exports', 'backups', 'documents']) {
            final dir = Directory(p.join(docsDir.path, folder));
            if (await dir.exists()) {
              await dir.delete(recursive: true);
            }
          }
          await for (final entity in docsDir.list(followLinks: false)) {
            if (entity is File) {
              final ext = p.extension(entity.path).toLowerCase();
              if (_documentExtensions.contains(ext)) {
                await entity.delete();
              }
            }
          }
        }
        final cacheDir = await _safeDir(_cacheDirectoryProvider);
        if (cacheDir != null && await cacheDir.exists()) {
          final exportsDir = Directory(p.join(cacheDir.path, 'exports'));
          if (await exportsDir.exists()) {
            await exportsDir.delete(recursive: true);
          }
        }
      }),
    );

    // 6. Limpiar todos los archivos temporales y buffers efímeros PII en RAM.
    results.add(
      await _runStep(stepTempAndBuffers, () async {
        final report = await _tempFileCleaner.cleanOnLogout();
        if (!report.isClean) {
          throw StateError(
            'Quedaron ${report.errorsCount} errores al limpiar temporales.',
          );
        }
      }),
    );

    // 7. Limpiar preferencias locales ligadas a datos clínicos, DLC y licencias.
    if (clearPreferences) {
      results.add(
        await _runStep(stepPreferences, () async {
          final prefs = await SharedPreferences.getInstance();
          final keys = prefs.getKeys().toList(growable: false);
          for (final key in keys) {
            if (_clinicalPrefPrefixes.any(key.startsWith)) {
              await prefs.remove(key);
            }
          }
        }),
      );
    }

    // 8. Purgar blobs cifrados en nube (si hay callback de sync/cuenta ZK).
    if (onPurgeCloudBlobs != null) {
      results.add(await _runStep(stepCloudBlobs, onPurgeCloudBlobs));
    }

    return UserDataWipeReport(
      steps: List.unmodifiable(results),
      completedAt: DateTime.now(),
    );
  }

  Future<WipeStepResult> _runStep(
    String step,
    Future<void> Function() action,
  ) async {
    try {
      await action();
      return WipeStepResult(step: step, succeeded: true);
    } catch (e) {
      return WipeStepResult(
        step: step,
        succeeded: false,
        error: e.toString(),
      );
    }
  }

  Future<void> _deleteEntity(FileSystemEntity entity) async {
    if (entity is File) {
      if (await entity.exists()) await entity.delete();
    } else if (entity is Directory) {
      if (await entity.exists()) await entity.delete(recursive: true);
    }
  }

  Future<Directory?> _safeDir(Future<Directory> Function() provider) async {
    try {
      return await provider();
    } catch (_) {
      return null;
    }
  }
}
