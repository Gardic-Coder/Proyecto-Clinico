import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/api/api_client.dart';
import 'package:mednexo/app/state/session.dart';
import 'package:mednexo/platform/secure/secure_store.dart';
import 'package:mednexo/platform/storage/web_clinical_storage.dart';
import 'package:mednexo/storage/temp_file_cleaner.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('NativeTempFileCleaner (#32)', () {
    late Directory root;
    late Directory cacheDir;
    late Directory sysTempDir;
    late Directory docsDir;
    late NativeTempFileCleaner cleaner;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('mednexo_temp_cleaner_');
      cacheDir = await Directory(p.join(root.path, 'cache')).create();
      sysTempDir = await Directory(p.join(root.path, 'system_temp')).create();
      docsDir = await Directory(p.join(root.path, 'docs')).create();
      cleaner = NativeTempFileCleaner(
        cacheDirectoryProvider: () async => cacheDir,
        systemTempDirectoryProvider: () async => sysTempDir,
        documentsDirectoryProvider: () async => docsDir,
      );
    });

    tearDown(() async {
      if (await root.exists()) {
        await root.delete(recursive: true);
      }
    });

    test('cleanOnStartup elimina temporales de audio, imagen, PDF/DOCX, tren y parciales',
        () async {
      // Temporales en el directorio cache de la app
      final audio = File(p.join(cacheDir.path, 'mednexo-1700000.wav'));
      final filtered = File(p.join(cacheDir.path, 'mednexo-filtered-1.jpg'));
      final pdfPage = File(p.join(cacheDir.path, 'mednexo-import-1-0.jpg'));
      final subDir = await Directory(p.join(cacheDir.path, 'page_train_1')).create();
      final thumb = File(p.join(subDir.path, 'thumb.jpg'));
      await audio.writeAsBytes(List.filled(128, 1));
      await filtered.writeAsBytes(List.filled(256, 2));
      await pdfPage.writeAsBytes(List.filled(64, 3));
      await thumb.writeAsBytes(List.filled(32, 4));

      // Huérfanos propios y ajenos en systemTemp
      final orphanOcr = File(p.join(sysTempDir.path, 'mednexo_ocr_999.jpg'));
      final foreignTemp = File(p.join(sysTempDir.path, 'other_app_keep.tmp'));
      await orphanOcr.writeAsBytes(List.filled(100, 5));
      await foreignTemp.writeAsBytes(List.filled(50, 6));

      // Artefactos parciales de modelos/DLC tras un crash vs modelos completos
      final whisperDir =
          await Directory(p.join(docsDir.path, 'models', 'whisper_base'))
              .create(recursive: true);
      final completeModel = File(p.join(whisperDir.path, 'base-encoder.int8.onnx'));
      final partialModel =
          File(p.join(whisperDir.path, 'base-decoder.int8.onnx.part'));
      await completeModel.writeAsBytes(List.filled(512, 7));
      await partialModel.writeAsBytes(List.filled(200, 8));

      final ragTmpDir =
          await Directory(p.join(docsDir.path, 'models', 'rag', '0.1.0.tmp'))
              .create(recursive: true);
      await File(p.join(ragTmpDir.path, 'corpus.db.part'))
          .writeAsBytes(List.filled(300, 9));

      final ragStableDir =
          await Directory(p.join(docsDir.path, 'models', 'rag', '0.1.0'))
              .create(recursive: true);
      final ragStableFile = File(p.join(ragStableDir.path, 'manifest.json'));
      await ragStableFile.writeAsString('{"ok":true}');

      final report = await cleaner.cleanOnStartup();

      expect(report.isClean, isTrue);
      expect(report.bytesFreed, 128 + 256 + 64 + 32 + 100 + 200 + 300);

      // Directorio cache queda completamente vacío
      expect(await cacheDir.list().toList(), isEmpty);

      // Huérfano de OCR borrado; archivo ajeno en systemTemp preservado
      expect(await orphanOcr.exists(), isFalse);
      expect(await foreignTemp.exists(), isTrue);

      // Parciales .part / .tmp borrados; modelos completos intactos
      expect(await partialModel.exists(), isFalse);
      expect(await ragTmpDir.exists(), isFalse);
      expect(await completeModel.exists(), isTrue);
      expect(await ragStableFile.exists(), isTrue);
    });

    test('cleanFlowArtifacts borra archivos de un flujo e ignora rutas inexistentes',
        () async {
      final f1 = File(p.join(cacheDir.path, 'flow-1.jpg'));
      final f2 = File(p.join(cacheDir.path, 'flow-2.wav'));
      await f1.writeAsBytes([1, 2, 3]);
      await f2.writeAsBytes([4, 5]);

      final report = await cleaner.cleanFlowArtifacts([
        f1.path,
        f2.path,
        p.join(cacheDir.path, 'does-not-exist.tmp'),
      ]);

      expect(report.filesDeleted, 2);
      expect(report.bytesFreed, 5);
      expect(report.errorsCount, 0);
      expect(await f1.exists(), isFalse);
      expect(await f2.exists(), isFalse);
    });

    test('cleanOnLogout borra temporales y ejecuta limpiadores de buffers PII en RAM',
        () async {
      final tempFile = File(p.join(cacheDir.path, 'mednexo-rec.wav'));
      await tempFile.writeAsBytes([9, 8, 7, 6]);

      final piiMapping = <String, String>{'[PACIENTE_1]': 'Juan Perez'};
      cleaner.registerEphemeralBufferCleaner(piiMapping.clear);

      final report = await cleaner.cleanOnLogout();

      expect(report.filesDeleted, 1);
      expect(report.buffersCleared, 1);
      expect(await tempFile.exists(), isFalse);
      expect(piiMapping, isEmpty);
    });

    test('Session.logout dispara onLogoutCleanup y purga temporales', () async {
      SharedPreferences.setMockInitialValues({});
      final tempFile = File(p.join(cacheDir.path, 'mednexo-session.wav'));
      await tempFile.writeAsBytes([1, 2, 3, 4]);

      var bufferCleared = false;
      cleaner.registerEphemeralBufferCleaner(() => bufferCleared = true);

      final session = Session(
        client: ApiClient(),
        secureStore: _FakeSecretKeyValueStore(),
        restoring: false,
        onLogoutCleanup: () async {
          await cleaner.cleanOnLogout();
        },
      );

      await session.logout();

      expect(await tempFile.exists(), isFalse);
      expect(bufferCleared, isTrue);
    });

    test('WebTempFileCleaner limpia caché web y buffers PII sin dart:io',
        () async {
      var webCacheCleared = false;
      var piiCleared = false;

      final webCleaner = WebTempFileCleaner(
        onClearWebCache: () async {
          webCacheCleared = true;
          return 1024;
        },
      );
      webCleaner.registerEphemeralBufferCleaner(() => piiCleared = true);

      final report = await webCleaner.cleanOnLogout();

      expect(webCacheCleared, isTrue);
      expect(piiCleared, isTrue);
      expect(report.bytesFreed, 1024);
      expect(report.buffersCleared, 1);
    });

    test('AndroidManifest declara permisos mínimos sin almacenamiento externo amplio',
        () async {
      final manifest = File('android/app/src/main/AndroidManifest.xml');
      expect(await manifest.exists(), isTrue);
      final xml = await manifest.readAsString();
      expect(xml, isNot(contains('READ_EXTERNAL_STORAGE')));
      expect(xml, isNot(contains('WRITE_EXTERNAL_STORAGE')));
      expect(xml, isNot(contains('MANAGE_EXTERNAL_STORAGE')));
      expect(xml, contains('android:allowBackup="false"'));
    });
  });
}

class _FakeSecretKeyValueStore implements SecretKeyValueStore {
  final Map<String, String> _values = <String, String>{};

  @override
  Future<void> delete(String key) async => _values.remove(key);

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async => _values[key] = value;
}
