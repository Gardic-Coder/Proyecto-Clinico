import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../platform/storage/temp_file_cleaner.dart';

/// Implementación nativa (Android/iOS/desktop) de [TempFileCleaner] (#32).
///
/// Gestiona el ciclo de vida de temporales para evitar PHI residual:
/// - Directorio temporal privado de la app (`getTemporaryDirectory`): audios
///   grabados/decodificados (`mednexo-*.wav`, `mednexo-dec-*.wav`), imágenes
///   filtradas (`mednexo-filtered-*.jpg`), páginas renderizadas de PDF/DOCX
///   (`mednexo-import-*.jpg`), copias de `image_picker`/`file_picker`/escáner,
///   miniaturas de tren multipágina y descargas parciales de actualizaciones.
/// - Huérfanos con prefijo propio en `Directory.systemTemp` (p. ej.
///   `mednexo_ocr_*.jpg` tras un cierre inesperado durante OCR on-device).
/// - Artefactos incompletos de descargas de modelos Whisper/DLC (`*.part` y
///   directorios de staging `*.tmp` dentro de `models/`), preservando modelos
///   ya instalados y verificados.
/// - Buffers efímeros en RAM registrados (p. ej. mappings PII).
class NativeTempFileCleaner implements TempFileCleaner {
  NativeTempFileCleaner({
    Future<Directory> Function()? cacheDirectoryProvider,
    Future<Directory> Function()? systemTempDirectoryProvider,
    Future<Directory> Function()? documentsDirectoryProvider,
  })  : _cacheDirectoryProvider =
            cacheDirectoryProvider ?? getTemporaryDirectory,
        _systemTempDirectoryProvider =
            systemTempDirectoryProvider ?? _defaultSystemTemp,
        _documentsDirectoryProvider =
            documentsDirectoryProvider ?? getApplicationDocumentsDirectory;

  static Future<Directory> _defaultSystemTemp() async => Directory.systemTemp;

  static const List<String> _ownedSystemTempFilePrefixes = <String>[
    'mednexo_ocr_',
    'mednexo-filtered-',
    'mednexo-import-',
    'mednexo-dec-',
  ];

  final Future<Directory> Function() _cacheDirectoryProvider;
  final Future<Directory> Function() _systemTempDirectoryProvider;
  final Future<Directory> Function() _documentsDirectoryProvider;

  final Set<VoidCallback> _bufferCleaners = <VoidCallback>{};

  @override
  Future<TempCleanupReport> cleanOnStartup() => _cleanAll(
        clearMemoryBuffers: false,
      );

  @override
  Future<TempCleanupReport> cleanOnLogout() => _cleanAll(
        clearMemoryBuffers: true,
      );

  @override
  Future<TempCleanupReport> cleanFlowArtifacts(Iterable<String> paths) async {
    var filesDeleted = 0;
    var directoriesDeleted = 0;
    var bytesFreed = 0;
    var errorsCount = 0;

    for (final rawPath in paths) {
      final path = rawPath.trim();
      if (path.isEmpty) continue;
      final type = await FileSystemEntity.type(path, followLinks: false);
      if (type == FileSystemEntityType.notFound) continue;
      try {
        if (type == FileSystemEntityType.file) {
          final file = File(path);
          final len = await file.length();
          await file.delete();
          filesDeleted++;
          bytesFreed += len;
        } else if (type == FileSystemEntityType.directory) {
          final dir = Directory(path);
          final len = await _directoryBytes(dir);
          await dir.delete(recursive: true);
          directoriesDeleted++;
          bytesFreed += len;
        }
      } catch (_) {
        errorsCount++;
      }
    }

    return TempCleanupReport(
      filesDeleted: filesDeleted,
      directoriesDeleted: directoriesDeleted,
      bytesFreed: bytesFreed,
      errorsCount: errorsCount,
      completedAt: DateTime.now(),
    );
  }

  @override
  Future<bool> deleteTempFile(String path) async {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return false;
    try {
      final file = File(trimmed);
      if (!await file.exists()) return false;
      await file.delete();
      return true;
    } catch (_) {
      return false;
    }
  }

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

  Future<TempCleanupReport> _cleanAll({
    required bool clearMemoryBuffers,
  }) async {
    final stats = _CleanupStats();

    final cacheDir = await _safeDir(_cacheDirectoryProvider);
    if (cacheDir != null && await cacheDir.exists()) {
      await _cleanDirectoryContents(cacheDir, stats);
    }

    final sysTemp = await _safeDir(_systemTempDirectoryProvider);
    if (sysTemp != null && await sysTemp.exists()) {
      final sameAsCache = cacheDir != null &&
          p.canonicalize(sysTemp.path) == p.canonicalize(cacheDir.path);
      if (!sameAsCache) {
        await _cleanOwnedSystemTempEntries(sysTemp, stats);
      }
    }

    final docsDir = await _safeDir(_documentsDirectoryProvider);
    if (docsDir != null && await docsDir.exists()) {
      final modelsDir = Directory(p.join(docsDir.path, 'models'));
      if (await modelsDir.exists()) {
        await _cleanPartialModelArtifacts(modelsDir, stats);
      }
    }

    final buffersCleared = clearMemoryBuffers ? clearEphemeralBuffers() : 0;

    return TempCleanupReport(
      filesDeleted: stats.filesDeleted,
      directoriesDeleted: stats.directoriesDeleted,
      bytesFreed: stats.bytesFreed,
      buffersCleared: buffersCleared,
      errorsCount: stats.errorsCount,
      completedAt: DateTime.now(),
    );
  }

  Future<void> _cleanDirectoryContents(
    Directory dir,
    _CleanupStats stats,
  ) async {
    try {
      await for (final entity in dir.list(followLinks: false)) {
        await _deleteEntity(entity, stats);
      }
    } catch (_) {
      stats.errorsCount++;
    }
  }

  /// Borra únicamente archivos temporales con prefijo específico de MedNexo
  /// dentro de `systemTemp` para nunca interferir con directorios o archivos
  /// de otros procesos o del SO.
  Future<void> _cleanOwnedSystemTempEntries(
    Directory sysTemp,
    _CleanupStats stats,
  ) async {
    try {
      await for (final entity in sysTemp.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        final isOwned = _ownedSystemTempFilePrefixes.any(name.startsWith);
        if (!isOwned) continue;
        await _deleteEntity(entity, stats);
      }
    } catch (_) {
      stats.errorsCount++;
    }
  }

  /// Elimina descargas interrumpidas (`*.part`) y directorios de staging
  /// (`*.tmp`) en `models/` sin borrar modelos completos ya validados.
  Future<void> _cleanPartialModelArtifacts(
    Directory modelsDir,
    _CleanupStats stats,
  ) async {
    try {
      await for (final entity in modelsDir.list(followLinks: false)) {
        final name = p.basename(entity.path);
        if (entity is File && (name.endsWith('.part') || name.endsWith('.tmp'))) {
          await _deleteEntity(entity, stats);
        } else if (entity is Directory) {
          if (name.endsWith('.tmp')) {
            await _deleteEntity(entity, stats);
          } else {
            await _cleanPartialModelArtifacts(entity, stats);
          }
        }
      }
    } catch (_) {
      stats.errorsCount++;
    }
  }

  Future<void> _deleteEntity(
    FileSystemEntity entity,
    _CleanupStats stats,
  ) async {
    try {
      if (entity is File) {
        final len = await entity.length();
        await entity.delete();
        stats.filesDeleted++;
        stats.bytesFreed += len;
      } else if (entity is Directory) {
        final len = await _directoryBytes(entity);
        await entity.delete(recursive: true);
        stats.directoriesDeleted++;
        stats.bytesFreed += len;
      }
    } catch (_) {
      stats.errorsCount++;
    }
  }

  Future<int> _directoryBytes(Directory dir) async {
    if (!await dir.exists()) return 0;
    var total = 0;
    try {
      await for (final entity
          in dir.list(recursive: true, followLinks: false)) {
        if (entity is File) {
          total += await entity.length();
        }
      }
    } catch (_) {}
    return total;
  }

  Future<Directory?> _safeDir(Future<Directory> Function() provider) async {
    try {
      return await provider();
    } catch (_) {
      return null;
    }
  }
}

class _CleanupStats {
  int filesDeleted = 0;
  int directoriesDeleted = 0;
  int bytesFreed = 0;
  int errorsCount = 0;
}
