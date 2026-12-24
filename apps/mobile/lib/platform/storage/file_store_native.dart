import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'file_store.dart';

/// Implementación nativa de [FileStore] sobre el sistema de archivos privado
/// de la app (`path_provider` + `dart:io`). Nunca se importa en web (#266).
class NativeFileStore implements FileStore {
  NativeFileStore({
    Future<Directory> Function()? cacheDirectoryProvider,
    Future<Directory> Function()? documentsDirectoryProvider,
  })  : _cacheDirectoryProvider =
            cacheDirectoryProvider ?? getTemporaryDirectory,
        _documentsDirectoryProvider =
            documentsDirectoryProvider ?? getApplicationDocumentsDirectory;

  final Future<Directory> Function() _cacheDirectoryProvider;
  final Future<Directory> Function() _documentsDirectoryProvider;

  @override
  bool get isPersistent => true;

  @override
  String? get fallbackReason => null;

  Future<Directory> _resolveDir(FileStoreNamespace namespace) async {
    final base = namespace == FileStoreNamespace.cache
        ? await _cacheDirectoryProvider()
        : await _documentsDirectoryProvider();
    final dir = namespace == FileStoreNamespace.cache
        ? base
        : Directory(p.join(base.path, namespace.dirName));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<File> _resolveFile(
    String name,
    FileStoreNamespace namespace,
  ) async {
    final sanitized = _validateFileName(name);
    final dir = await _resolveDir(namespace);
    return File(p.join(dir.path, sanitized));
  }

  @override
  Future<Uint8List?> readBytes(
    String name, {
    FileStoreNamespace namespace = FileStoreNamespace.documents,
  }) async {
    final file = await _resolveFile(name, namespace);
    if (!await file.exists()) return null;
    return file.readAsBytes();
  }

  @override
  Future<void> writeBytes(
    String name,
    Uint8List bytes, {
    FileStoreNamespace namespace = FileStoreNamespace.documents,
  }) async {
    final file = await _resolveFile(name, namespace);
    await file.writeAsBytes(bytes, flush: true);
  }

  @override
  Future<bool> exists(
    String name, {
    FileStoreNamespace namespace = FileStoreNamespace.documents,
  }) async {
    final file = await _resolveFile(name, namespace);
    return file.exists();
  }

  @override
  Future<bool> delete(
    String name, {
    FileStoreNamespace namespace = FileStoreNamespace.documents,
  }) async {
    final file = await _resolveFile(name, namespace);
    if (!await file.exists()) return false;
    await file.delete();
    return true;
  }

  @override
  Future<List<String>> listNames({
    FileStoreNamespace namespace = FileStoreNamespace.documents,
  }) async {
    final dir = await _resolveDir(namespace);
    if (!await dir.exists()) return const <String>[];
    final names = <String>[];
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is File) {
        names.add(p.basename(entity.path));
      }
    }
    names.sort();
    return List<String>.unmodifiable(names);
  }

  @override
  Future<int> clearNamespace(FileStoreNamespace namespace) async {
    final dir = await _resolveDir(namespace);
    if (!await dir.exists()) return 0;
    var removed = 0;
    await for (final entity in dir.list(followLinks: false)) {
      try {
        if (entity is File) {
          await entity.delete();
          removed++;
        } else if (entity is Directory) {
          await entity.delete(recursive: true);
          removed++;
        }
      } catch (_) {}
    }
    return removed;
  }

  static String _validateFileName(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty ||
        trimmed.contains('..') ||
        trimmed.contains('/') ||
        trimmed.contains('\\')) {
      throw ArgumentError.value(
        raw,
        'name',
        'Nombre de archivo inválido o con path traversal.',
      );
    }
    return trimmed;
  }
}
