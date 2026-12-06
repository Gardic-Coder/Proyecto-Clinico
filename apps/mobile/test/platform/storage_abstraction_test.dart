import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/calculators/models/calculator_definition.dart';
import 'package:mednexo/calculators/registry/asset_calculator_source.dart';
import 'package:mednexo/platform/platforms.dart';
import 'package:mednexo/platform/secure/keystore_secure_store.dart';
import 'package:mednexo/platform/storage/native_clinical_storage.dart';
import 'package:mednexo/platform/storage/web_clinical_storage.dart';
import 'package:mednexo/storage/local_storage_controller.dart';
import 'package:mednexo/templates/models/template_models.dart';
import 'package:mednexo/templates/registry/asset_template_source.dart';

class _EmptyTemplateSource implements OfficialTemplateSource {
  @override
  Future<List<Template>> loadSeedTemplates() async => const <Template>[];
}

class _EmptyCalculatorSource implements OfficialCalculatorSource {
  @override
  Future<List<CalculatorDefinition>> loadOfficialCalculators() async =>
      const <CalculatorDefinition>[];
}

void main() {
  group('Selección de plataforma', () {
    test('nativo expone almacenamiento clínico y de uso reales', () {
      final backend = createPlatformBackend();
      addTearDown(backend.clinicalStorage.dispose);

      expect(isWebPlatform, isFalse);
      expect(backend.name, 'native');
      expect(backend.isWeb, isFalse);
      expect(backend.clinicalStorage, isNotNull);
      expect(backend.storageUsage, isNotNull);
      expect(backend.secretKeyValueStore, isNotNull);
      expect(backend.secretStore, isNotNull);
    });

    test('web arranca sin persistencia local y sin Drift', () async {
      final storage = WebClinicalStorage();

      expect(storage.status, StorageStatus.uninitialized);
      await storage.initialize();
      expect(storage.status, StorageStatus.ready);
      expect(storage.isReady, isTrue);
      expect(storage.hasDecryptionError, isFalse);
      expect(storage.databaseFilePath, isNull);
      expect(storage.noteRepository, isNull);
      expect(storage.noteDraftStore, isNull);
      expect(storage.templateRegistry, isNull);
      expect(storage.calculatorRegistry, isNull);
      expect(await storage.getTemplateVersion('tpl', 1), isNull);

      storage.dispose();
    });

    test('web no reporta archivos ni cuota local', () async {
      const usage = WebStorageUsage();
      final snapshot = await usage.inspect();

      expect(snapshot.totalBytes, 0);
      expect(snapshot.hasDatabaseFile, isFalse);
      expect(snapshot.isDatabaseEncrypted, isFalse);
      expect(await usage.clearTemporaryCache(), 0);
    });
  });

  group('NativeClinicalStorage', () {
    test('envuelve el controlador y refleja su estado', () async {
      final dir = Directory.systemTemp.createTempSync('mednexo_248_');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });

      final controller = LocalStorageController(
        directoryProvider: () async => dir,
        secureStore: InMemorySecureKeyValueStore(),
        officialTemplateSource: _EmptyTemplateSource(),
        officialCalculatorSource: _EmptyCalculatorSource(),
      );
      final storage = NativeClinicalStorage(controller: controller);

      expect(storage.status, StorageStatus.uninitialized);
      await storage.initialize();
      expect(storage.isReady, isTrue);
      expect(storage.status, StorageStatus.ready);
      expect(storage.databaseFilePath, isNotNull);
      expect(storage.noteRepository, isNotNull);
      expect(storage.noteDraftStore, isNotNull);
      expect(storage.templateRegistry, isNotNull);

      final usage = NativeStorageUsage(storage);
      final snapshot = await usage.inspect();
      expect(snapshot.hasDatabaseFile, isTrue);
      expect(snapshot.isDatabaseEncrypted, isTrue);

      await storage.close();
      storage.dispose();
    });
  });

  group('SecureStore', () {
    test('redondea ciphertext en el almacén clave-valor', () async {
      final kv = InMemorySecureKeyValueStore();
      final store = KeystoreSecretStore(kv);
      final payload = Uint8List.fromList([1, 2, 3, 4]);

      expect(await store.readEncrypted('dek'), isNull);
      await store.writeEncrypted('dek', payload);
      expect(await store.readEncrypted('dek'), payload);
      await store.delete('dek');
      expect(await store.readEncrypted('dek'), isNull);
    });

    test('el almacén en memoria no persiste en SharedPreferences', () async {
      final store = InMemorySecureKeyValueStore();
      await store.write('mednexo.access_token', 'tok');

      expect(store.debugSnapshot['mednexo.access_token'], 'tok');
      await store.delete('mednexo.access_token');
      expect(store.debugSnapshot, isEmpty);
    });
  });
}
