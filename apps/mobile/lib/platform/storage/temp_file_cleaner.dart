import 'package:flutter/foundation.dart';

/// Resultado de una pasada de limpieza de archivos temporales y cachés efímeras.
class TempCleanupReport {
  const TempCleanupReport({
    this.filesDeleted = 0,
    this.directoriesDeleted = 0,
    this.bytesFreed = 0,
    this.buffersCleared = 0,
    this.errorsCount = 0,
    required this.completedAt,
  });

  final int filesDeleted;
  final int directoriesDeleted;
  final int bytesFreed;
  final int buffersCleared;
  final int errorsCount;
  final DateTime completedAt;

  int get totalEntriesDeleted => filesDeleted + directoriesDeleted;

  bool get isClean => errorsCount == 0;
}

/// Contrato neutral de plataforma para la gestión del ciclo de vida de
/// archivos temporales, artefactos parciales (DLC/modelos/importación) y
/// buffers efímeros en memoria (p. ej. mappings PII).
///
/// No expone `dart:io` para mantener la compatibilidad con Flutter Web/PWA.
abstract interface class TempFileCleaner {
  /// Limpieza al arrancar la aplicación (incluye recuperación tras crash:
  /// borra temporales huérfanos de audio/imagen/OCR/importación y descargas
  /// parciales `.part` / `.tmp`).
  Future<TempCleanupReport> cleanOnStartup();

  /// Limpieza exhaustiva al cerrar sesión o finalizar la sesión clínica:
  /// borra temporales, caché web/efímera y limpia los buffers en memoria
  /// registrados (como mappings PII).
  Future<TempCleanupReport> cleanOnLogout();

  /// Elimina explícitamente los archivos temporales generados por un flujo
  /// (grabación, filtro de imagen, importación PDF/DOCX, tren multipágina).
  Future<TempCleanupReport> cleanFlowArtifacts(Iterable<String> paths);

  /// Elimina un único archivo temporal de forma segura (mejor esfuerzo).
  Future<bool> deleteTempFile(String path);

  /// Registra un callback para limpiar buffers efímeros en RAM (p. ej.
  /// mappings PII temporales) cuando se cierre el flujo o la sesión.
  void registerEphemeralBufferCleaner(VoidCallback cleaner);

  /// Desregistra un callback previamente añadido con
  /// [registerEphemeralBufferCleaner].
  void unregisterEphemeralBufferCleaner(VoidCallback cleaner);

  /// Ejecuta todos los limpiadores de buffers efímeros registrados en RAM.
  int clearEphemeralBuffers();
}

/// Implementación sin operaciones de disco para tests y entornos donde el
/// almacenamiento en archivos no aplica directamente.
class NoopTempFileCleaner implements TempFileCleaner {
  NoopTempFileCleaner();

  final Set<VoidCallback> _bufferCleaners = <VoidCallback>{};

  @override
  Future<TempCleanupReport> cleanOnStartup() async => TempCleanupReport(
        completedAt: DateTime.now(),
      );

  @override
  Future<TempCleanupReport> cleanOnLogout() async {
    final cleared = clearEphemeralBuffers();
    return TempCleanupReport(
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
}
