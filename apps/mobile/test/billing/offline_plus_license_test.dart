import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/billing/offline_plus_license.dart';
import 'package:mednexo/platform/secure/keystore_secure_store.dart';

class _FakeOfflinePlusBackend implements OfflinePlusStoreBackend {
  _FakeOfflinePlusBackend(this.signingKeyPair);

  final SimpleKeyPair signingKeyPair;
  bool purchased = false;
  bool refunded = false;

  Future<SignedOfflineLicense> _issue(String accountId, String deviceId) async {
    final payload = OfflinePlusLicensePayload(
      licenseId: 'lic-offline-001',
      productId: kOfflinePlusProductId,
      accountHash: await SignedOfflineLicense.hashOpaque('mednexo-acc', accountId),
      deviceHash: await SignedOfflineLicense.hashOpaque('mednexo-dev', deviceId),
      issuedAtUtc: DateTime.utc(2026, 12, 24, 10, 0),
    );
    return SignedOfflineLicense.sign(
      payload: payload,
      signingKeyPair: signingKeyPair,
    );
  }

  @override
  Future<SignedOfflineLicense> purchase({
    required String accountId,
    required String deviceId,
  }) async {
    purchased = true;
    return _issue(accountId, deviceId);
  }

  @override
  Future<SignedOfflineLicense?> restore({
    required String accountId,
    required String deviceId,
  }) async {
    if (!purchased || refunded) return null;
    return _issue(accountId, deviceId);
  }

  @override
  Future<bool> isLicenseRevoked({required String licenseId}) async => refunded;
}

void main() {
  group('OfflinePlusPurchaseController (#244)', () {
    late SimpleKeyPair keyPair;
    late SimplePublicKey pubKey;

    setUp(() async {
      keyPair = await Ed25519().newKeyPair();
      pubKey = await keyPair.extractPublicKey();
    });

    test('compra desbloquea DLC, valida 100% offline sin PII y revoca en refund',
        () async {
      final store = InMemorySecureKeyValueStore();
      final backend = _FakeOfflinePlusBackend(keyPair);
      final ctrl = OfflinePlusPurchaseController(
        backend: backend,
        secureStore: store,
        publicKey: pubKey,
        isWeb: false,
      );
      addTearDown(ctrl.dispose);

      expect(ctrl.isAvailable, isTrue);
      expect(ctrl.isDlcUnlocked, isFalse);

      // 1. Compra nativa desbloquea DLC y guarda licencia firmada sin PII.
      final ok = await ctrl.purchase(
        accountId: 'dr.martinez@hospital.org',
        deviceId: 'android-pixel-01',
      );
      expect(ok, isTrue);
      expect(ctrl.isDlcUnlocked, isTrue);

      final persisted =
          await store.read('mednexo.offline_plus.signed_license') ?? '';
      expect(persisted, isNotEmpty);
      expect(persisted, isNot(contains('dr.martinez@hospital.org')));
      expect(persisted, isNot(contains('android-pixel-01')));

      // 2. Reinicio sin red: validación offline Ed25519 mantiene acceso.
      final offlineCtrl = OfflinePlusPurchaseController(
        backend: backend,
        secureStore: store,
        publicKey: pubKey,
        isWeb: false,
      );
      addTearDown(offlineCtrl.dispose);
      expect(
        await offlineCtrl.loadAndVerifyOffline(
          accountId: 'dr.martinez@hospital.org',
          deviceId: 'android-pixel-01',
        ),
        isTrue,
      );
      expect(offlineCtrl.isDlcUnlocked, isTrue);

      // Dispositivo distinto con copia del fichero -> rechazado!
      expect(
        await offlineCtrl.loadAndVerifyOffline(
          accountId: 'dr.martinez@hospital.org',
          deviceId: 'dispositivo-ajeno',
        ),
        isFalse,
      );

      // 3. Restore en dispositivo nuevo funciona correctamente.
      final newDeviceStore = InMemorySecureKeyValueStore();
      final newDeviceCtrl = OfflinePlusPurchaseController(
        backend: backend,
        secureStore: newDeviceStore,
        publicKey: pubKey,
        isWeb: false,
      );
      addTearDown(newDeviceCtrl.dispose);
      expect(
        await newDeviceCtrl.restore(
          accountId: 'dr.martinez@hospital.org',
          deviceId: 'ios-iphone-02',
        ),
        isTrue,
      );
      expect(newDeviceCtrl.isDlcUnlocked, isTrue);

      // 4. Refund revoca el acceso de forma segura y borra la licencia.
      backend.refunded = true;
      await newDeviceCtrl.syncRevocationStatus();
      expect(newDeviceCtrl.state, OfflinePlusPurchaseState.revoked);
      expect(newDeviceCtrl.isDlcUnlocked, isFalse);
      expect(
        await newDeviceStore.read('mednexo.offline_plus.signed_license'),
        isNull,
      );
    });

    test('firma manipulada es rechazada offline y PWA bloquea compra de DLC',
        () async {
      final store = InMemorySecureKeyValueStore();
      final backend = _FakeOfflinePlusBackend(keyPair);

      final forged = {
        'payload': {
          'license_id': 'lic-forged',
          'product_id': kOfflinePlusProductId,
          'account_hash':
              await SignedOfflineLicense.hashOpaque('mednexo-acc', 'acc-1'),
          'device_hash':
              await SignedOfflineLicense.hashOpaque('mednexo-dev', 'dev-1'),
          'issued_at': DateTime.utc(2026, 12, 24).toIso8601String(),
          'revoked': false,
        },
        'signature': base64Encode(List<int>.filled(64, 7)),
      };
      await store.write('mednexo.offline_plus.signed_license', jsonEncode(forged));

      final nativeCtrl = OfflinePlusPurchaseController(
        backend: backend,
        secureStore: store,
        publicKey: pubKey,
        isWeb: false,
      );
      addTearDown(nativeCtrl.dispose);
      expect(
        await nativeCtrl.loadAndVerifyOffline(
          accountId: 'acc-1',
          deviceId: 'dev-1',
        ),
        isFalse,
      );

      final pwaCtrl = OfflinePlusPurchaseController(
        backend: backend,
        secureStore: InMemorySecureKeyValueStore(),
        publicKey: pubKey,
        isWeb: true,
      );
      addTearDown(pwaCtrl.dispose);
      expect(pwaCtrl.isAvailable, isFalse);
      expect(pwaCtrl.state, OfflinePlusPurchaseState.unavailableOnWeb);
      await expectLater(
        () => pwaCtrl.purchase(accountId: 'acc-1', deviceId: 'web-1'),
        throwsUnsupportedError,
      );
    });
  });
}
