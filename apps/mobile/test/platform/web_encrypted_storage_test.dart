import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/platform/storage/web_clinical_storage.dart';
import 'package:mednexo/platform/storage/web_encrypted_cache.dart';
import 'package:mednexo/security/zk_entity_cipher.dart';
import 'package:mednexo/security/zk_entity_type.dart';
import 'package:mednexo/security/zk_master_key.dart';

ZkEntityCipher _testCipher({String userId = 'user-web-1'}) {
  final mk = ZkMasterKey.fromBytes(
    Uint8List.fromList(List<int>.generate(32, (i) => (i * 7 + 11) & 0xff)),
    keyVersion: 1,
  );
  return ZkEntityCipher(userId: userId, masterKey: mk);
}

void main() {
  group('EncryptedWebCacheStore (#250)', () {
    test('persiste solo blobs cifrados sin texto clínico en claro', () async {
      final backend = InMemoryIndexedDbBackend();
      final cipher = _testCipher();
      final store = EncryptedWebCacheStore(backend: backend, cipher: cipher);

      const secretClinicalText = 'Paciente sintetico con dolor toracico agudo';
      await store.putPlaintextEntity(
        entityType: ZkEntityType.note,
        entityId: 'note-1',
        version: 1,
        payload: {
          'id': 'note-1',
          'title': 'Evolución cardiología',
          'content': secretClinicalText,
        },
      );

      final rawDump = backend.debugDumpRawRecords();
      expect(rawDump.isNotEmpty, isTrue);
      for (final rawValue in rawDump.values) {
        expect(rawValue, isNot(contains(secretClinicalText)));
        expect(rawValue, isNot(contains('Evolución cardiología')));
        expect(rawValue, isNot(contains('toracico')));
      }

      final decrypted =
          await store.getDecryptedEntity(ZkEntityType.note, 'note-1');
      expect(decrypted?['content'], equals(secretClinicalText));
    });

    test('simula eviction Safari iOS y recupera la nota desde la nube ZK',
        () async {
      final backend = InMemoryIndexedDbBackend();
      final cipher = _testCipher();
      final cloudBlobs = <EncryptedEntity>[];

      final store = EncryptedWebCacheStore(
        backend: backend,
        cipher: cipher,
        fetchCloudBlobs: () async => List<EncryptedEntity>.of(cloudBlobs),
      );

      final blob = await store.putPlaintextEntity(
        entityType: ZkEntityType.note,
        entityId: 'note-evict-1',
        version: 1,
        payload: {
          'id': 'note-evict-1',
          'title': 'Alta hospitalaria',
          'content': 'Control en 7 días con analítica sintética.',
        },
      );
      cloudBlobs.add(blob);

      // Simulación de expulsión tras 7 días en Safari iOS.
      backend.simulateBrowserEviction();
      expect(backend.debugDumpRawRecords(), isEmpty);

      final health = await store.detectEvictionAndResync();
      expect(health.evictionDetected, isTrue);
      expect(health.rehydratedCount, equals(1));
      expect(store.lastEvictionDetectedAt, isNotNull);

      final recovered =
          await store.getDecryptedEntity(ZkEntityType.note, 'note-evict-1');
      expect(recovered?['title'], equals('Alta hospitalaria'));
    });

    test('búsqueda descifra en RAM y no persiste ningún índice en claro',
        () async {
      final backend = InMemoryIndexedDbBackend();
      final cipher = _testCipher();
      final store = EncryptedWebCacheStore(backend: backend, cipher: cipher);

      await store.putPlaintextEntity(
        entityType: ZkEntityType.note,
        entityId: 'n-search-1',
        version: 1,
        payload: {
          'id': 'n-search-1',
          'title': 'Urgencias pediatría',
          'body': 'Fiebre persistente de 38.5 grados',
        },
      );
      await store.putPlaintextEntity(
        entityType: ZkEntityType.note,
        entityId: 'n-search-2',
        version: 1,
        payload: {
          'id': 'n-search-2',
          'title': 'Control dermatología',
          'body': 'Lesión benigna estable',
        },
      );

      final results = await store.searchInRam('pediatria');
      expect(results, hasLength(1));
      expect(results.first['id'], equals('n-search-1'));

      // Ningún índice de búsqueda se persiste en el backend.
      final keys = await backend.listKeys();
      expect(keys.any((k) => k.contains('index') || k.contains('fts')), isFalse);
      for (final raw in backend.debugDumpRawRecords().values) {
        expect(raw.toLowerCase(), isNot(contains('pediatria')));
        expect(raw.toLowerCase(), isNot(contains('fiebre')));
      }
    });

    test('modo solo nube no escribe en IndexedDB y sigue leyendo desde nube',
        () async {
      final backend = InMemoryIndexedDbBackend();
      final cipher = _testCipher();
      final cloudBlob = await cipher.encrypt(
        entityType: ZkEntityType.note,
        entityId: 'n-cloud-only',
        version: 1,
        payload: {'id': 'n-cloud-only', 'title': 'Nota solo nube'},
      );

      final store = EncryptedWebCacheStore(
        backend: backend,
        cipher: cipher,
        initialCloudOnlyMode: true,
        fetchCloudBlobs: () async => [cloudBlob],
      );

      final loaded =
          await store.getDecryptedEntity(ZkEntityType.note, 'n-cloud-only');
      expect(loaded?['title'], equals('Nota solo nube'));
      expect(backend.debugDumpRawRecords(), isEmpty);

      final search = await store.searchInRam('solo nube');
      expect(search, hasLength(1));
    });

    test('logout borra caché cifrada y dispara destrucción de claves de sesión',
        () async {
      final backend = InMemoryIndexedDbBackend(grantPersistence: true);
      final cipher = _testCipher();
      var keysCleared = false;

      final store = EncryptedWebCacheStore(
        backend: backend,
        cipher: cipher,
        onClearSessionKeys: () async {
          keysCleared = true;
        },
      );

      expect(await store.tryRequestPersistentStorage(), isTrue);
      await store.putPlaintextEntity(
        entityType: ZkEntityType.note,
        entityId: 'n-logout',
        version: 1,
        payload: {'id': 'n-logout', 'title': 'Temporal'},
      );

      final usage = WebStorageUsage(encryptedCache: store);
      final snapBefore = await usage.inspect();
      expect(snapBefore.cacheBytes, greaterThan(0));
      expect(snapBefore.activeNotesCount, equals(1));
      expect(snapBefore.isDatabaseEncrypted, isTrue);

      final storage = WebClinicalStorage(encryptedCache: store);
      await storage.wipeAllLocalData();

      expect(keysCleared, isTrue);
      expect(backend.debugDumpRawRecords(), isEmpty);
      final snapAfter = await usage.inspect();
      expect(snapAfter.cacheBytes, equals(0));
    });
  });
}
