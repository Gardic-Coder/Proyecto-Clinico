import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/security/security.dart';

Uint8List _hex(String value) {
  final normalized = value.replaceAll(RegExp(r'\s+'), '');
  if (normalized.length.isOdd) {
    throw ArgumentError('Hex impar');
  }
  return Uint8List.fromList([
    for (var i = 0; i < normalized.length; i += 2)
      int.parse(normalized.substring(i, i + 2), radix: 16),
  ]);
}

String _toHex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main() {
  group('KDF test vectors', () {
    test('Argon2id v19 cumple el vector RFC 9106 §5.3', () async {
      final algorithm = Argon2id(
        parallelism: 4,
        memory: 32,
        iterations: 3,
        hashLength: 32,
      );
      final derived = await algorithm.deriveKey(
        secretKey: SecretKey(List<int>.filled(32, 1)),
        nonce: List<int>.filled(16, 2),
        optionalSecret: List<int>.filled(8, 3),
        associatedData: List<int>.filled(12, 4),
      );
      expect(
        _toHex(await derived.extractBytes()),
        '0d640df58d78766c08c037a34a8b53c9'
        'd01ef0452d75b65eb52520e96b01e659',
      );
    });

    test('PBKDF2-HMAC-SHA256 cumple vectores conocidos', () async {
      final algorithm = Pbkdf2(
        macAlgorithm: Hmac.sha256(),
        iterations: 1,
        bits: 256,
      );
      final one = await algorithm.deriveKeyFromPassword(
        password: 'password',
        nonce: utf8.encode('salt'),
      );
      expect(
        _toHex(await one.extractBytes()),
        '120fb6cffcf8b32c43e7225256c4f837'
        'a86548c92ccc35480805987cb70be17b',
      );

      final twoAlgorithm = Pbkdf2(
        macAlgorithm: Hmac.sha256(),
        iterations: 2,
        bits: 256,
      );
      final two = await twoAlgorithm.deriveKeyFromPassword(
        password: 'password',
        nonce: utf8.encode('salt'),
      );
      expect(
        _toHex(await two.extractBytes()),
        'ae4d0c95af6b46d32d0adff928f06dd0'
        '2a303f8ef3c251dfd6e2d85a95474c43',
      );
    });

    test('HKDF-SHA256 cumple el vector RFC 5869 caso 1', () async {
      final output = await ZkKdf.hkdfSha256(
        inputKeyMaterial: _hex('0b' * 22),
        salt: _hex('000102030405060708090a0b0c'),
        info: _hex('f0f1f2f3f4f5f6f7f8f9'),
        outputLength: 42,
      );
      expect(
        _toHex(output),
        '3cb25f25faacd57a90434f64d0362f2a'
        '2d2d0a90cf1a5a4c5db02d56ecc4c5bf'
        '34007208d5b887185865',
      );
    });

    test('AES-256-GCM cumple el vector NIST con IV cero', () async {
      final algorithm = AesGcm.with256bits();
      final box = await algorithm.encrypt(
        Uint8List(16),
        secretKey: SecretKey(Uint8List(32)),
        nonce: Uint8List(12),
      );
      expect(
        _toHex(box.cipherText),
        'cea7403d4d606b6e074ec5d3baf39d18',
      );
      expect(
        _toHex(box.mac.bytes),
        'd0d1c8a799996bf0265b98b5d48ab919',
      );
    });

    test('rechaza parámetros KDF por debajo del mínimo o versión desconocida',
        () {
      const weak = ZkKdfParameters(
        algorithm: ZkKdfAlgorithm.argon2id,
        version: 1,
        memoryKiB: 1024,
        iterations: 1,
        parallelism: 1,
        hashLength: 32,
        saltLength: 16,
      );
      expect(weak.validate, throwsA(isA<ZkFormatException>()));

      const futureVersion = ZkKdfParameters(
        algorithm: ZkKdfAlgorithm.argon2id,
        version: 2,
        memoryKiB: 64 * 1024,
        iterations: 3,
        parallelism: 1,
        hashLength: 32,
        saltLength: 16,
      );
      expect(futureVersion.validate, throwsA(isA<ZkFormatException>()));
    });
  });

  group('Wrap/unwrap de la MK', () {
    final masterBytes = List<int>.generate(32, (i) => i);
    final kekBytes = List<int>.generate(32, (i) => 255 - i);

    test('envuelve y desenvuelve la MK con AAD correcta', () async {
      final master = ZkMasterKey.fromBytes(masterBytes, keyVersion: 1);
      final kek = SecretKeyData(Uint8List.fromList(kekBytes));
      final wrapper = ZkKeyWrapper(random: SystemZkSecureRandom());
      final aad = ZkAad.masterKeyWrap(
        userId: 'user-1',
        keyVersion: 1,
        context: 'password',
      );

      final wrapped = await wrapper.wrap(
        key: master.secretKey,
        wrappingKey: kek,
        aad: aad,
        nonceKeyId: 'test-wrap',
      );
      expect(wrapped.iv, hasLength(12));
      expect(wrapped.authTag, hasLength(16));

      final unwrapped = await wrapper.unwrap(
        wrapped: wrapped,
        wrappingKey: kek,
        aad: aad,
      );
      expect(
        await unwrapped.extractBytes(),
        masterBytes,
      );
    });

    test('falla con AAD de otro usuario, versión o contexto', () async {
      final master = ZkMasterKey.fromBytes(masterBytes, keyVersion: 1);
      final kek = SecretKeyData(Uint8List.fromList(kekBytes));
      final wrapper = ZkKeyWrapper(random: SystemZkSecureRandom());
      final wrapped = await wrapper.wrap(
        key: master.secretKey,
        wrappingKey: kek,
        aad: ZkAad.masterKeyWrap(
          userId: 'user-1',
          keyVersion: 1,
          context: 'password',
        ),
        nonceKeyId: 'test-wrap',
      );

      await expectLater(
        () => wrapper.unwrap(
          wrapped: wrapped,
          wrappingKey: kek,
          aad: ZkAad.masterKeyWrap(
            userId: 'user-2',
            keyVersion: 1,
            context: 'password',
          ),
        ),
        throwsA(isA<ZkAuthenticationException>()),
      );
      await expectLater(
        () => wrapper.unwrap(
          wrapped: wrapped,
          wrappingKey: kek,
          aad: ZkAad.masterKeyWrap(
            userId: 'user-1',
            keyVersion: 1,
            context: 'recovery',
          ),
        ),
        throwsA(isA<ZkAuthenticationException>()),
      );
    });

    test('falla si el ciphertext o tag se alteran', () async {
      final master = ZkMasterKey.fromBytes(masterBytes, keyVersion: 1);
      final kek = SecretKeyData(Uint8List.fromList(kekBytes));
      final wrapper = ZkKeyWrapper(random: SystemZkSecureRandom());
      final aad = ZkAad.masterKeyWrap(
        userId: 'user-1',
        keyVersion: 1,
        context: 'password',
      );
      final wrapped = await wrapper.wrap(
        key: master.secretKey,
        wrappingKey: kek,
        aad: aad,
        nonceKeyId: 'test-wrap',
      );

      final tampered = ZkWrappedKey(
        iv: wrapped.iv,
        ciphertext: Uint8List.fromList(wrapped.ciphertext)..[0] ^= 1,
        authTag: wrapped.authTag,
      );
      await expectLater(
        () => wrapper.unwrap(
          wrapped: tampered,
          wrappingKey: kek,
          aad: aad,
        ),
        throwsA(isA<ZkAuthenticationException>()),
      );
    });

    test('provisiona, desbloquea, cambia contraseña y persiste el envelope',
        () async {
      const fastKdf = ZkKdfParameters(
        algorithm: ZkKdfAlgorithm.argon2id,
        version: 1,
        memoryKiB: 32 * 1024,
        iterations: 2,
        parallelism: 1,
        hashLength: 32,
        saltLength: 16,
      );
      final service = ZkMasterKeyService();
      final provisioned = await service.provision(
        userId: 'user-1',
        password: 'correct horse battery staple',
        kdf: fastKdf,
      );

      expect(provisioned.envelope.kdf, fastKdf);
      expect(provisioned.envelope.salt, hasLength(16));
      expect(provisioned.envelope.wrappedMasterKey.ciphertext, hasLength(32));

      final restored = await service.unlock(
        userId: 'user-1',
        password: 'correct horse battery staple',
        envelope: provisioned.envelope,
      );
      expect(
        await restored.extractBytes(),
        await provisioned.masterKey.extractBytes(),
      );

      await expectLater(
        () => service.unlock(
          userId: 'user-1',
          password: 'wrong password',
          envelope: provisioned.envelope,
        ),
        throwsA(isA<ZkWrongPasswordException>()),
      );

      final rotated = await service.changePassword(
        userId: 'user-1',
        envelope: provisioned.envelope,
        currentPassword: 'correct horse battery staple',
        newPassword: 'nueva contraseña segura',
      );
      final afterRotation = await service.unlock(
        userId: 'user-1',
        password: 'nueva contraseña segura',
        envelope: rotated,
      );
      expect(
        await afterRotation.extractBytes(),
        await provisioned.masterKey.extractBytes(),
      );

      final store = InMemoryZkKeyStore();
      await store.save('user-1', rotated);
      final loaded = await store.load('user-1');
      expect(loaded, isNotNull);
      expect(loaded!.toJson(), rotated.toJson());
      await store.delete('user-1');
      expect(await store.load('user-1'), isNull);
    });

    test('el envelope serializado no contiene la MK ni la contraseña', () async {
      final service = ZkMasterKeyService();
      final provisioned = await service.provision(
        userId: 'user-1',
        password: 'correct horse battery staple',
        kdf: const ZkKdfParameters(
          algorithm: ZkKdfAlgorithm.argon2id,
          version: 1,
          memoryKiB: 32 * 1024,
          iterations: 2,
          parallelism: 1,
          hashLength: 32,
          saltLength: 16,
        ),
      );
      final serialized = provisioned.envelope.toJsonString();
      final mkHex = _toHex(await provisioned.masterKey.extractBytes());
      expect(serialized, isNot(contains(mkHex)));
      expect(serialized, isNot(contains('correct horse battery staple')));
      expect(serialized, isNot(contains('"mk"')));
      expect(serialized, isNot(contains('"kek"')));
      expect(serialized, isNot(contains('"recovery')));
    });
  });
}
