import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/platform/platforms.dart';
import 'package:mednexo/platform/storage/database_factory_native.dart';
import 'package:mednexo/platform/storage/database_factory_web.dart';
import 'package:mednexo/platform/storage/file_store_native.dart';
import 'package:mednexo/platform/storage/file_store_web.dart';
import 'package:path/path.dart' as p;

void main() {
  group('FileStore por plataforma (#266)', () {
    test('NativeFileStore persiste bytes por namespace y bloquea path traversal',
        () async {
      final root = await Directory.systemTemp.createTemp('mednexo_filestore_');
      addTearDown(() async {
        if (await root.exists()) await root.delete(recursive: true);
      });
      final cacheDir = await Directory(p.join(root.path, 'cache')).create();
      final docsDir = await Directory(p.join(root.path, 'docs')).create();

      final store = NativeFileStore(
        cacheDirectoryProvider: () async => cacheDir,
        documentsDirectoryProvider: () async => docsDir,
      );

      expect(store.isPersistent, isTrue);
      expect(store.fallbackReason, isNull);

      final data = Uint8List.fromList([10, 20, 30, 40]);
      await store.writeBytes('nota.bin', data,
          namespace: FileStoreNamespace.exports);
      expect(
        await store.exists('nota.bin', namespace: FileStoreNamespace.exports),
        isTrue,
      );
      expect(
        await store.readBytes('nota.bin',
            namespace: FileStoreNamespace.exports),
        data,
      );
      expect(
        await store.listNames(namespace: FileStoreNamespace.exports),
        ['nota.bin'],
      );
      expect(
        await store.exists('nota.bin', namespace: FileStoreNamespace.backups),
        isFalse,
      );

      // Protección contra path traversal
      await expectLater(
        store.writeBytes('../escape.bin', data),
        throwsArgumentError,
      );

      expect(
        await store.delete('nota.bin', namespace: FileStoreNamespace.exports),
        isTrue,
      );
      expect(
        await store.exists('nota.bin', namespace: FileStoreNamespace.exports),
        isFalse,
      );
    });

    test('WebFileStore opera sin dart:io y anuncia fallback de #250', () async {
      final store = WebFileStore();

      expect(store.isPersistent, isFalse);
      expect(store.fallbackReason, contains('#250'));

      final bytes = Uint8List.fromList([1, 2, 3]);
      await store.writeBytes('ephemeral.bin', bytes);
      expect(await store.readBytes('ephemeral.bin'), bytes);
      expect(await store.clearNamespace(FileStoreNamespace.documents), 1);
      expect(await store.readBytes('ephemeral.bin'), isNull);
    });
  });

  group('DatabaseFactory por plataforma (#266)', () {
    test('NativeDatabaseFactory soporta BD cifrada local', () {
      const factory = NativeDatabaseFactory();
      expect(factory.supportsLocalEncryptedDb, isTrue);
      expect(factory.fallbackReason, isNull);
      final PlatformStorage storage = factory.openClinicalStorage();
      addTearDown(storage.dispose);
      expect(storage.status, StorageStatus.uninitialized);
    });

    test('WebDatabaseFactory no abre SQLite y devuelve stub web seguro',
        () async {
      const factory = WebDatabaseFactory();
      expect(factory.supportsLocalEncryptedDb, isFalse);
      expect(factory.fallbackReason, contains('#250'));

      final PlatformStorage storage = factory.openClinicalStorage();
      await storage.initialize();
      expect(storage.isReady, isTrue);
      expect(storage.databaseFilePath, isNull);
      expect(storage.noteRepository, isNull);
      expect(storage.noteDraftStore, isNull);
      storage.dispose();
    });

    test('PlatformBackend expone FileStore y DatabaseFactory resueltos', () {
      final backend = createPlatformBackend();
      addTearDown(backend.clinicalStorage.dispose);

      expect(backend.fileStore.isPersistent, isTrue);
      expect(backend.databaseFactory, isNotNull);
      expect(backend.databaseFactory!.supportsLocalEncryptedDb, isTrue);
    });
  });

  group('Aislamiento de grafo web y UI compartida (#266)', () {
    test('archivos web y bootstrap web nunca importan Drift, sqlite3, dart:io ni Keystore',
        () async {
      const webFiles = [
        'lib/bootstrap/app_bootstrap_web.dart',
        'lib/web/web_shell.dart',
        'lib/platform/storage/web_clinical_storage.dart',
        'lib/platform/storage/file_store_web.dart',
        'lib/platform/storage/database_factory_web.dart',
        'lib/platform/storage/storage_factory_web.dart',
      ];
      const forbidden = [
        "dart:io",
        "dart:ffi",
        "package:drift",
        "package:sqlite3",
        "package:path_provider",
        "package:flutter_secure_storage",
      ];

      for (final path in webFiles) {
        final directiveLines = (await File(path).readAsLines())
            .where((line) {
              final trimmed = line.trim();
              return trimmed.startsWith('import ') ||
                  trimmed.startsWith('export ');
            })
            .join('\n');
        for (final token in forbidden) {
          expect(
            directiveLines,
            isNot(contains(token)),
            reason: '$path no debe importar $token en el grafo web',
          );
        }
      }
    });

    test('la UI compartida no importa mednexo_database.dart ni repositorios Drift',
        () async {
      for (final dirPath in const ['lib/app', 'lib/features']) {
        final dir = Directory(dirPath);
        await for (final entity in dir.list(recursive: true)) {
          if (entity is! File || !entity.path.endsWith('.dart')) continue;
          final content = await entity.readAsString();
          expect(
            content,
            isNot(contains('mednexo_database.dart')),
            reason: '${entity.path} no debe importar mednexo_database.dart',
          );
          expect(
            content,
            isNot(contains('repositories/drift_')),
            reason: '${entity.path} no debe importar repositorios Drift',
          );
        }
      }
    });
  });
}
