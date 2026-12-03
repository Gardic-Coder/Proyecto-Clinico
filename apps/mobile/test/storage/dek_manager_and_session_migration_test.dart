import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mednexo/api/api_client.dart';
import 'package:mednexo/app/state/session.dart';
import 'package:mednexo/storage/storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('DekManager', () {
    test('genera una DEK CSPRNG de 256 bits válida y la reutiliza al reiniciar',
        () async {
      final store = InMemorySecureKeyValueStore();
      final manager = DekManager(secureStore: store);

      final dek1 = await manager.getOrCreateDek(databaseFileExists: false);
      expect(DekManager.isValidDekHex(dek1), isTrue);
      expect(dek1.length, 64);

      // Reabrir con la BD ya existente debe devolver exactamente la misma DEK.
      final dek2 = await manager.getOrCreateDek(databaseFileExists: true);
      expect(dek2, dek1);

      // Otra generación produce un valor distinto (entropía CSPRNG).
      final fresh = manager.generateDekHex();
      expect(DekManager.isValidDekHex(fresh), isTrue);
      expect(fresh, isNot(dek1));
    });

    test(
        'rechaza regenerar clave silenciosamente si el archivo de BD ya existe y falta DEK',
        () async {
      final store = InMemorySecureKeyValueStore();
      final manager = DekManager(secureStore: store);

      await expectLater(
        () => manager.getOrCreateDek(databaseFileExists: true),
        throwsA(
          isA<DatabaseDecryptionException>().having(
            (e) => e.reason,
            'reason',
            DecryptionFailureReason.missingKeyForExistingDatabase,
          ),
        ),
      );
      expect(store.debugSnapshot, isEmpty);
    });

    test('rechaza DEK corrupta en Keystore sin sobrescribirla', () async {
      final store = InMemorySecureKeyValueStore(
        initialValues: {DekManager.defaultStorageKey: 'not-a-valid-dek'},
      );
      final manager = DekManager(secureStore: store);

      await expectLater(
        () => manager.getOrCreateDek(databaseFileExists: false),
        throwsA(
          isA<DatabaseDecryptionException>().having(
            (e) => e.reason,
            'reason',
            DecryptionFailureReason.corruptedKey,
          ),
        ),
      );
      expect(
        store.debugSnapshot[DekManager.defaultStorageKey],
        'not-a-valid-dek',
      );
    });

    test('destroyDek elimina la clave del Keystore', () async {
      final store = InMemorySecureKeyValueStore();
      final manager = DekManager(secureStore: store);

      final dek = await manager.getOrCreateDek(databaseFileExists: false);
      expect(await manager.readExistingDek(), dek);

      await manager.destroyDek();
      expect(await manager.readExistingDek(), isNull);
    });

    test('propaga SecureStorageException si el Keystore falla', () async {
      final store = InMemorySecureKeyValueStore(
        failReadsWith: StateError('Keystore unavailable'),
      );
      final manager = DekManager(secureStore: store);

      await expectLater(
        () => manager.getOrCreateDek(databaseFileExists: false),
        throwsA(isA<SecureStorageException>()),
      );
    });
  });

  group('UuidV7', () {
    test('genera identificadores RFC 9562 válidos y ordenables en el tiempo',
        () {
      final t1 = DateTime.utc(2026, 1, 1, 10, 0, 0);
      final t2 = DateTime.utc(2026, 1, 1, 10, 0, 1);

      final id1 = UuidV7.generate(timestamp: t1);
      final id2 = UuidV7.generate(timestamp: t2);

      expect(UuidV7.isValid(id1), isTrue);
      expect(UuidV7.isValid(id2), isTrue);
      expect(id1.compareTo(id2), lessThan(0));
    });
  });

  group('Session — migración de tokens a SecureKeyValueStore', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('migra tokens legacy desde SharedPreferences al Keystore y borra los planos',
        () async {
      SharedPreferences.setMockInitialValues({
        'mednexo.access_token': 'legacy-access',
        'mednexo.refresh_token': 'legacy-refresh',
        'mednexo.email': 'medico@mednexo.local',
      });
      final secureStore = InMemorySecureKeyValueStore();

      final session = Session(
        secureStore: secureStore,
        client: ApiClient(
          httpClient: MockClient((req) async {
            if (req.url.path == '/v1/me') {
              return http.Response(
                jsonEncode({'id': 'u1', 'email': 'medico@mednexo.local'}),
                200,
              );
            }
            return http.Response('{}', 404);
          }),
        ),
      );

      await session.restore();

      expect(session.isAuthenticated, isTrue);
      expect(await secureStore.read('mednexo.access_token'), 'legacy-access');
      expect(await secureStore.read('mednexo.refresh_token'), 'legacy-refresh');

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('mednexo.access_token'), isNull);
      expect(prefs.getString('mednexo.refresh_token'), isNull);
      expect(prefs.getString('mednexo.email'), 'medico@mednexo.local');
    });

    test('logout elimina tokens tanto de Keystore como de SharedPreferences',
        () async {
      SharedPreferences.setMockInitialValues({
        'mednexo.email': 'medico@mednexo.local',
      });
      final secureStore = InMemorySecureKeyValueStore(
        initialValues: {
          'mednexo.access_token': 'acc-live',
          'mednexo.refresh_token': 'ref-live',
        },
      );

      final session = Session(
        secureStore: secureStore,
        client: ApiClient(
          httpClient: MockClient((req) async {
            if (req.url.path == '/v1/me') {
              return http.Response(
                jsonEncode({'id': 'u1', 'email': 'medico@mednexo.local'}),
                200,
              );
            }
            return http.Response('{}', 200);
          }),
        ),
      );

      await session.restore();
      expect(session.isAuthenticated, isTrue);

      await session.logout();

      expect(session.isAuthenticated, isFalse);
      expect(await secureStore.read('mednexo.access_token'), isNull);
      expect(await secureStore.read('mednexo.refresh_token'), isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('mednexo.email'), isNull);
    });
  });
}
