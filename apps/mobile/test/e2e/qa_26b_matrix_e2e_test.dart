import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/billing/offline_plus_license.dart';
import 'package:mednexo/billing/plan_entitlements.dart';
import 'package:mednexo/platform/secure/keystore_secure_store.dart';
import 'package:mednexo/platform/secure/pwa_web_session.dart';
import 'package:mednexo/security/zk_entity_cipher.dart';
import 'package:mednexo/security/zk_entity_type.dart';
import 'package:mednexo/security/zk_master_key.dart';
import 'package:mednexo/sync/zk_sync_engine.dart';

class _NoopStoreBackend implements OfflinePlusStoreBackend {
  @override
  Future<bool> isLicenseRevoked({required String licenseId}) async => false;

  @override
  Future<SignedOfflineLicense> purchase({
    required String accountId,
    required String deviceId,
  }) =>
      throw StateError('No debe invocarse en PWA');

  @override
  Future<SignedOfflineLicense?> restore({
    required String accountId,
    required String deviceId,
  }) async =>
      null;
}

void main() {
  group('QA 26b — Matriz E2E multiplataforma (Android / iOS / PWA / ZK / Cuotas)',
      () {
    test('PWA nunca ofrece ni activa DLC local; nativo sí soporta Offline Plus',
        () async {
      final kp = await Ed25519().newKeyPair();
      final pub = await kp.extractPublicKey();

      expect(PlanEntitlementMatrix.offlinePlus.isAvailableFor(isWeb: true),
          isFalse);
      expect(PlanEntitlementMatrix.offlinePlus.isAvailableFor(isWeb: false),
          isTrue);
      expect(PlanEntitlementMatrix.plus.isAvailableFor(isWeb: true), isTrue);

      final pwaCtrl = OfflinePlusPurchaseController(
        backend: _NoopStoreBackend(),
        secureStore: InMemorySecureKeyValueStore(),
        publicKey: pub,
        isWeb: true,
      );
      addTearDown(pwaCtrl.dispose);
      expect(pwaCtrl.isAvailable, isFalse);
      await expectLater(
        () => pwaCtrl.purchase(accountId: 'acc', deviceId: 'safari-pwa'),
        throwsUnsupportedError,
      );
    });

    test('Sesión PWA RAM-only y sync ZK sobreviven expulsión de storage sin fugas',
        () async {
      final sessionMgr = PwaWebSessionManager(
        inactivityTimeout: const Duration(minutes: 30),
      );
      addTearDown(sessionMgr.dispose);
      sessionMgr.setAccessToken('jwt-ephemeral-pwa-26b');
      expect(sessionMgr.hasActiveToken, isTrue);

      // Dispositivo 1 (PWA Safari) sube nota cifrada ZK; tras simular expulsión
      // de IndexedDB local, Dispositivo 2 / sesión limpia recupera todo cifrado.
      final cloud = InMemoryZkSyncCloudServer();
      final mk = ZkMasterKey.fromBytes(
        Uint8List.fromList(List<int>.generate(32, (i) => i + 1)),
        keyVersion: 1,
      );
      final cipher = ZkEntityCipher(masterKey: mk, userId: 'u-26b');

      final plainNote = <String, dynamic>{
        'title': 'Evolucion sintetica 26b',
        'content': 'Paciente sintetico estable sin PHI real',
      };
      final encrypted = await cipher.encrypt(
        entityType: ZkEntityType.note,
        entityId: 'note-26b-1',
        version: 1,
        payload: plainNote,
      );
      final pushRes = await cloud.pushBlob(
        userId: 'u-26b',
        blob: encrypted,
        baseVersion: 0,
      );
      expect(pushRes.accepted, isTrue);

      // Verificar cero texto plano en el blob subido a la nube.
      final wireJson = jsonEncode(encrypted.toJson());
      expect(wireJson, isNot(contains('Evolucion sintetica 26b')));
      expect(wireJson, isNot(contains('Paciente sintetico')));

      // Recuperación tras expulsión de almacenamiento local (cursor=0).
      final page = await cloud.pullBlobs(userId: 'u-26b', cursor: '0');
      expect(page.blobs, hasLength(1));
      final restored = await cipher.decrypt(page.blobs.first);
      expect(restored['title'], 'Evolucion sintetica 26b');
      expect(restored['content'], 'Paciente sintetico estable sin PHI real');
    });
  });
}
