import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'local_storage_controller.dart';
import 'mednexo_database.dart';

/// Instantánea del almacenamiento local ocupado por MedNexo en el dispositivo.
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

/// Servicio para inspeccionar el uso real de almacenamiento local (BD cifrada,
/// caché temporal y modelos de IA) y limpiar la caché temporal sin tocar los
/// datos clínicos ni las claves.
class StorageUsageService {
  StorageUsageService({
    this.storageController,
    Future<Directory> Function()? supportDirectoryProvider,
    Future<Directory> Function()? cacheDirectoryProvider,
    Future<Directory> Function()? documentsDirectoryProvider,
    this.databaseFileName = LocalStorageController.defaultDatabaseFileName,
  })  : _supportDirectoryProvider =
            supportDirectoryProvider ?? getApplicationSupportDirectory,
        _cacheDirectoryProvider =
            cacheDirectoryProvider ?? getTemporaryDirectory,
        _documentsDirectoryProvider =
            documentsDirectoryProvider ?? getApplicationDocumentsDirectory;

  final LocalStorageController? storageController;
  final Future<Directory> Function() _supportDirectoryProvider;
  final Future<Directory> Function() _cacheDirectoryProvider;
  final Future<Directory> Function() _documentsDirectoryProvider;
  final String databaseFileName;

  Future<StorageUsageSnapshot> inspect() async {
    final supportDir = await _safeDir(_supportDirectoryProvider);
    final cacheDir = await _safeDir(_cacheDirectoryProvider);
    final docsDir = await _safeDir(_documentsDirectoryProvider);

    final dbFile = storageController?.databaseFile ??
        (supportDir != null
            ? File(p.join(supportDir.path, databaseFileName))
            : null);

    var databaseBytes = 0;
    var hasDatabaseFile = false;
    if (dbFile != null) {
      for (final candidatePath in [
        dbFile.path,
        '${dbFile.path}-wal',
        '${dbFile.path}-shm',
      ]) {
        final candidate = File(candidatePath);
        if (await candidate.exists()) {
          if (candidatePath == dbFile.path) {
            hasDatabaseFile = true;
          }
          databaseBytes += await candidate.length();
        }
      }
    }

    final cacheBytes =
        cacheDir != null ? await _directoryBytes(cacheDir) : 0;

    final modelsDir =
        docsDir != null ? Directory(p.join(docsDir.path, 'models')) : null;
    final modelsBytes =
        modelsDir != null ? await _directoryBytes(modelsDir) : 0;

    final db = storageController?.database;
    var activeNotesCount = 0;
    var customTemplatesCount = 0;
    var customCalculatorsCount = 0;
    if (db != null) {
      activeNotesCount = await _countQuery(
        db,
        'SELECT COUNT(*) AS cnt FROM notes WHERE deleted_at IS NULL',
      );
      customTemplatesCount = await _countQuery(
        db,
        "SELECT COUNT(*) AS cnt FROM templates WHERE origin = 'user' AND archived_at IS NULL",
      );
      customCalculatorsCount = await _countQuery(
        db,
        'SELECT COUNT(*) AS cnt FROM user_calculators',
      );
    }

    return StorageUsageSnapshot(
      databaseBytes: databaseBytes,
      cacheBytes: cacheBytes,
      modelsBytes: modelsBytes,
      activeNotesCount: activeNotesCount,
      customTemplatesCount: customTemplatesCount,
      customCalculatorsCount: customCalculatorsCount,
      isDatabaseEncrypted: db != null || hasDatabaseFile,
      hasDatabaseFile: hasDatabaseFile,
      measuredAt: DateTime.now(),
    );
  }

  /// Elimina los archivos del directorio temporal de la aplicación y devuelve
  /// los bytes liberados. Nunca toca la base de datos cifrada ni las claves.
  Future<int> clearTemporaryCache() async {
    final cacheDir = await _safeDir(_cacheDirectoryProvider);
    if (cacheDir == null || !await cacheDir.exists()) return 0;

    var freed = 0;
    await for (final entity in cacheDir.list(followLinks: false)) {
      freed += await _deleteEntityMeasuringBytes(entity);
    }
    return freed;
  }

  Future<Directory?> _safeDir(Future<Directory> Function() provider) async {
    try {
      return await provider();
    } catch (_) {
      return null;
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
    } catch (_) {
      // Ignora entradas inaccesibles del sistema operativo.
    }
    return total;
  }

  Future<int> _deleteEntityMeasuringBytes(FileSystemEntity entity) async {
    try {
      if (entity is File) {
        final len = await entity.length();
        await entity.delete();
        return len;
      }
      if (entity is Directory) {
        final len = await _directoryBytes(entity);
        await entity.delete(recursive: true);
        return len;
      }
    } catch (_) {
      // Ignora archivos bloqueados temporalmente por el SO.
    }
    return 0;
  }

  Future<int> _countQuery(MedNexoDatabase db, String sql) async {
    try {
      final row = await db.customSelect(sql).getSingle();
      return row.read<int>('cnt');
    } catch (_) {
      return 0;
    }
  }
}
