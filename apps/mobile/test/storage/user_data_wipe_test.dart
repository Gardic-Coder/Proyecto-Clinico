import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/app/state/app_scope.dart';
import 'package:mednexo/calculators/registry/calculator_registry.dart';
import 'package:mednexo/features/settings/storage_settings_screen.dart';
import 'package:mednexo/platform/secure/secure_store.dart';
import 'package:mednexo/platform/storage/clinical_storage.dart';
import 'package:mednexo/platform/storage/web_clinical_storage.dart';
import 'package:mednexo/security/zk_key_store.dart';
import 'package:mednexo/storage/dek_manager.dart';
import 'package:mednexo/storage/temp_file_cleaner.dart';
import 'package:mednexo/storage/user_data_wipe_service.dart';
import 'package:mednexo/templates/models/template_models.dart';
import 'package:mednexo/templates/registry/template_registry.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('UserDataWipeService (#40)', () {
    late Directory root;
    late Directory supportDir;
    late Directory docsDir;
    late Directory cacheDir;
    late _FakeSecretStore secureStore;
    late NativeTempFileCleaner tempCleaner;

    setUp(() async {
      SharedPreferences.setMockInitialValues({
        'mednexo.dlc.pro_mode_enabled': true,
        'mednexo.dlc.installed_version': '0.1.0',
        'mednexo.calculators.favorites': ['imc'],
        'mednexo.server_url': 'https://mednexo-api.gardic-coder.dev',
      });
      root = await Directory.systemTemp.createTemp('mednexo_wipe_test_');
      supportDir = await Directory(p.join(root.path, 'support')).create();
      docsDir = await Directory(p.join(root.path, 'docs')).create();
      cacheDir = await Directory(p.join(root.path, 'cache')).create();
      secureStore = _FakeSecretStore();
      tempCleaner = NativeTempFileCleaner(
        cacheDirectoryProvider: () async => cacheDir,
        systemTempDirectoryProvider: () async => cacheDir,
        documentsDirectoryProvider: () async => docsDir,
      );
    });

    tearDown(() async {
      if (await root.exists()) {
        await root.delete(recursive: true);
      }
    });

    test(
        'borrado total elimina BD, DEK, claves ZK, ONNX/RAG/CIE-10, docs, temporales y buffers PII',
        () async {
      // 1. BD cifrada + WAL/SHM + backup pre-migración
      await File(p.join(supportDir.path, 'mednexo_clinical.db'))
          .writeAsBytes([1, 2, 3]);
      await File(p.join(supportDir.path, 'mednexo_clinical.db-wal'))
          .writeAsBytes([4, 5]);
      await File(p.join(supportDir.path, 'mednexo_clinical.db-shm'))
          .writeAsBytes([6, 7]);
      await File(p.join(supportDir.path, 'mednexo_clinical.db.v2.bak'))
          .writeAsBytes([8, 9]);

      // 2. DEK + ZK envelope + licencia DLC en almacén seguro
      await secureStore.write(DekManager.defaultStorageKey, 'a' * 64);
      await secureStore.write(
        SecureZkKeyStore.storageKeyFor('user-123'),
        '{"wrapped_mk":"secret"}',
      );
      await secureStore.write('mednexo.dlc.license', 'signed-license-blob');

      // 3. Modelos ONNX, RAG ligero, índice CIE-10
      final whisperDir =
          await Directory(p.join(docsDir.path, 'models', 'whisper_small'))
              .create(recursive: true);
      await File(p.join(whisperDir.path, 'small-encoder.int8.onnx'))
          .writeAsBytes([10, 11]);
      final ragDir = await Directory(p.join(docsDir.path, 'models', 'rag', '0.1.0'))
          .create(recursive: true);
      await File(p.join(ragDir.path, 'rag_lite.sqlite')).writeAsBytes([12, 13]);
      final cie10Dir =
          await Directory(p.join(docsDir.path, 'cie10')).create(recursive: true);
      await File(p.join(cie10Dir.path, 'cie10.index')).writeAsBytes([14, 15]);

      // 4. Documentos importados/exportados
      final importsDir = await Directory(p.join(docsDir.path, 'imports'))
          .create(recursive: true);
      await File(p.join(importsDir.path, 'historia.pdf')).writeAsBytes([16]);
      await File(p.join(docsDir.path, 'respaldo.mnx')).writeAsBytes([17]);

      // 5. Temporales + buffer PII en memoria
      await File(p.join(cacheDir.path, 'mednexo-rec.wav')).writeAsBytes([18]);
      final piiMapping = <String, String>{'[DOC_1]': 'V-12345678'};
      tempCleaner.registerEphemeralBufferCleaner(piiMapping.clear);

      var cloudPurged = false;
      final service = UserDataWipeService(
        secureStore: secureStore,
        supportDirectoryProvider: () async => supportDir,
        documentsDirectoryProvider: () async => docsDir,
        cacheDirectoryProvider: () async => cacheDir,
        tempFileCleaner: tempCleaner,
      );

      final report = await service.wipeAll(
        userId: 'user-123',
        onPurgeCloudBlobs: () async => cloudPurged = true,
      );

      expect(report.isComplete, isTrue);
      expect(report.failedSteps, isEmpty);
      expect(cloudPurged, isTrue);

      // Verificación de directorios vacíos de datos clínicos
      expect(await supportDir.list().toList(), isEmpty);
      expect(await docsDir.list().toList(), isEmpty);
      expect(await cacheDir.list().toList(), isEmpty);

      // Claves y secretos destruidos
      expect(await secureStore.read(DekManager.defaultStorageKey), isNull);
      expect(
        await secureStore.read(SecureZkKeyStore.storageKeyFor('user-123')),
        isNull,
      );
      expect(await secureStore.read('mednexo.dlc.license'), isNull);

      // Buffers PII vaciados
      expect(piiMapping, isEmpty);

      // Preferencias clínicas/DLC borradas, configuración de servidor preservada
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('mednexo.dlc.pro_mode_enabled'), isNull);
      expect(prefs.getStringList('mednexo.calculators.favorites'), isNull);
      expect(
        prefs.getString('mednexo.server_url'),
        'https://mednexo-api.gardic-coder.dev',
      );
    });

    test(
        'ante un fallo a mitad de borrado continúa destruyendo DEK, claves y archivos y permite reintentar',
        () async {
      await File(p.join(supportDir.path, 'mednexo_clinical.db'))
          .writeAsBytes([1, 2, 3]);
      await secureStore.write(DekManager.defaultStorageKey, 'b' * 64);
      await File(p.join(cacheDir.path, 'mednexo-img.jpg')).writeAsBytes([4, 5]);

      var failCloud = true;
      final service = UserDataWipeService(
        secureStore: secureStore,
        supportDirectoryProvider: () async => supportDir,
        documentsDirectoryProvider: () async => docsDir,
        cacheDirectoryProvider: () async => cacheDir,
        tempFileCleaner: tempCleaner,
      );

      final firstAttempt = await service.wipeAll(
        onPurgeCloudBlobs: () async {
          if (failCloud) throw StateError('offline');
        },
      );

      expect(firstAttempt.isComplete, isFalse);
      expect(firstAttempt.failedSteps.map((s) => s.step),
          contains(UserDataWipeService.stepCloudBlobs));
      // Las fases críticas locales sí se completaron
      expect(firstAttempt.stepSucceeded(UserDataWipeService.stepDatabase),
          isTrue);
      expect(firstAttempt.stepSucceeded(UserDataWipeService.stepDek), isTrue);
      expect(
        firstAttempt.stepSucceeded(UserDataWipeService.stepTempAndBuffers),
        isTrue,
      );
      expect(await secureStore.read(DekManager.defaultStorageKey), isNull);
      expect(await supportDir.list().toList(), isEmpty);
      expect(await cacheDir.list().toList(), isEmpty);

      // Reintento una vez disponible la red
      failCloud = false;
      final retryAttempt = await service.wipeAll(
        onPurgeCloudBlobs: () async {},
      );
      expect(retryAttempt.isComplete, isTrue);
    });

    test('WebClinicalStorage.wipeAllLocalData dispara purga de caché web y nube',
        () async {
      var webCacheWiped = false;
      var cloudPurged = false;
      final webStorage = WebClinicalStorage(
        onWipeWebCache: () async => webCacheWiped = true,
        onPurgeCloudBlobs: () async => cloudPurged = true,
      );

      await webStorage.initialize();
      await webStorage.wipeAllLocalData(reinitialize: false);

      expect(webCacheWiped, isTrue);
      expect(cloudPurged, isTrue);
      expect(webStorage.status, StorageStatus.uninitialized);
    });
  });

  testWidgets('StorageSettingsScreen exige confirmación BORRAR para borrado total',
      (tester) async {
    final storage = _FakeClinicalStorage();
    final usage = _FakeStorageUsage();

    await tester.pumpWidget(
      MaterialApp(
        home: StorageScope(
          storage: storage,
          child: StorageSettingsScreen(usageService: usage),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Borrar todos los datos locales'),
      200,
    );
    await tester.tap(find.text('Borrar todos los datos locales'));
    await tester.pumpAndSettle();

    final confirmButton = find.widgetWithText(
      FilledButton,
      'Eliminar datos locales',
    );
    expect(
      tester.widget<FilledButton>(confirmButton).onPressed,
      isNull,
    );

    await tester.enterText(find.byType(TextField), 'BORRAR');
    await tester.pump();
    expect(
      tester.widget<FilledButton>(confirmButton).onPressed,
      isNotNull,
    );

    await tester.tap(confirmButton);
    await tester.pumpAndSettle();

    expect(storage.wipeCalls, 1);
  });
}

class _FakeSecretStore implements SecretKeyValueStore {
  final Map<String, String> _values = <String, String>{};

  @override
  Future<void> delete(String key) async => _values.remove(key);

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async => _values[key] = value;
}

class _FakeClinicalStorage extends ChangeNotifier implements ClinicalStorage {
  int wipeCalls = 0;

  @override
  StorageStatus get status => StorageStatus.ready;
  @override
  String? get errorMessage => null;
  @override
  bool get isReady => true;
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
  Future<void> initialize() async {}
  @override
  Future<void> close() async {}
  @override
  Future<void> wipeAllLocalData({bool reinitialize = false}) async {
    wipeCalls++;
  }
}

class _FakeStorageUsage implements StorageUsage {
  @override
  Future<int> clearTemporaryCache() async => 0;

  @override
  Future<StorageUsageSnapshot> inspect() async => StorageUsageSnapshot(
        databaseBytes: 1024,
        cacheBytes: 512,
        modelsBytes: 2048,
        activeNotesCount: 2,
        customTemplatesCount: 1,
        customCalculatorsCount: 0,
        isDatabaseEncrypted: true,
        hasDatabaseFile: true,
        measuredAt: DateTime(2026, 12, 23),
      );
}
