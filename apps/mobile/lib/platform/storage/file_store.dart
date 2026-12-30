import 'dart:typed_data';

/// Espacio lógico aislado para almacenar archivos binarios por plataforma
/// (#266 — Parte 2 de #248).
enum FileStoreNamespace {
  cache('cache'),
  documents('documents'),
  exports('exports'),
  backups('backups');

  const FileStoreNamespace(this.dirName);

  final String dirName;
}

/// Contrato neutral de plataforma para leer, escribir y eliminar archivos sin
/// exponer `dart:io` ni `path_provider` a la UI compartida.
abstract interface class FileStore {
  /// `true` cuando los archivos persisten en disco local (Android/iOS/desktop).
  /// `false` en PWA cuando solo existe almacenamiento efímero en memoria hasta
  /// que #250 conecte IndexedDB/OPFS cifrado.
  bool get isPersistent;

  /// Razón legible si el almacén opera en modo degradado/stub (p. ej. web).
  String? get fallbackReason;

  Future<Uint8List?> readBytes(
    String name, {
    FileStoreNamespace namespace = FileStoreNamespace.documents,
  });

  Future<void> writeBytes(
    String name,
    Uint8List bytes, {
    FileStoreNamespace namespace = FileStoreNamespace.documents,
  });

  Future<bool> exists(
    String name, {
    FileStoreNamespace namespace = FileStoreNamespace.documents,
  });

  Future<bool> delete(
    String name, {
    FileStoreNamespace namespace = FileStoreNamespace.documents,
  });

  Future<List<String>> listNames({
    FileStoreNamespace namespace = FileStoreNamespace.documents,
  });

  Future<int> clearNamespace(FileStoreNamespace namespace);
}

/// Implementación en memoria de [FileStore] para tests y modo web efímero sin
/// `dart:io`.
class InMemoryFileStore implements FileStore {
  InMemoryFileStore({
    this.fallbackReason =
        'Almacenamiento web efímero pendiente de IndexedDB/OPFS (#250).',
  });

  final Map<FileStoreNamespace, Map<String, Uint8List>> _buckets =
      <FileStoreNamespace, Map<String, Uint8List>>{};

  @override
  bool get isPersistent => false;

  @override
  final String? fallbackReason;

  @override
  Future<Uint8List?> readBytes(
    String name, {
    FileStoreNamespace namespace = FileStoreNamespace.documents,
  }) async {
    final data = _buckets[namespace]?[_sanitizeName(name)];
    return data == null ? null : Uint8List.fromList(data);
  }

  @override
  Future<void> writeBytes(
    String name,
    Uint8List bytes, {
    FileStoreNamespace namespace = FileStoreNamespace.documents,
  }) async {
    final bucket = _buckets.putIfAbsent(
      namespace,
      () => <String, Uint8List>{},
    );
    bucket[_sanitizeName(name)] = Uint8List.fromList(bytes);
  }

  @override
  Future<bool> exists(
    String name, {
    FileStoreNamespace namespace = FileStoreNamespace.documents,
  }) async =>
      _buckets[namespace]?.containsKey(_sanitizeName(name)) ?? false;

  @override
  Future<bool> delete(
    String name, {
    FileStoreNamespace namespace = FileStoreNamespace.documents,
  }) async =>
      _buckets[namespace]?.remove(_sanitizeName(name)) != null;

  @override
  Future<List<String>> listNames({
    FileStoreNamespace namespace = FileStoreNamespace.documents,
  }) async =>
      List<String>.unmodifiable(
        (_buckets[namespace]?.keys.toList() ?? <String>[])..sort(),
      );

  @override
  Future<int> clearNamespace(FileStoreNamespace namespace) async {
    final removed = _buckets.remove(namespace);
    return removed?.length ?? 0;
  }

  static String _sanitizeName(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty ||
        trimmed.contains('..') ||
        trimmed.contains('/') ||
        trimmed.contains('\\')) {
      throw ArgumentError.value(
        raw,
        'name',
        'Nombre de archivo inválido o con traversal.',
      );
    }
    return trimmed;
  }
}
