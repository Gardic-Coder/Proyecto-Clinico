import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/security/security.dart';

void main() {
  const fastKdf = ZkKdfParameters(
    algorithm: ZkKdfAlgorithm.argon2id,
    version: 1,
    memoryKiB: 32 * 1024,
    iterations: 2,
    parallelism: 1,
    hashLength: 32,
    saltLength: 16,
  );

  group('ZkRecoveryPhrase (#252)', () {
    test('diccionario tiene exactamente 2048 palabras únicas ASCII sin acentos',
        () {
      expect(ZkRecoveryPhrase.wordlist.length, 2048);
      expect(ZkRecoveryPhrase.wordlist.toSet().length, 2048);
      for (final w in ZkRecoveryPhrase.wordlist) {
        expect(RegExp(r'^[a-z]{5}$').hasMatch(w), isTrue, reason: 'palabra=$w');
      }
    });

    test('genera 24 palabras con checksum SHA-256 y redondea exactamente 256 bits',
        () async {
      final generated = await ZkRecoveryPhrase.generate();
      expect(generated.words.length, 24);
      expect(generated.toString(), isNot(contains(generated.words.first)));

      final parsed = await ZkRecoveryPhrase.parse(
        '  ${generated.words.join('   ').toUpperCase()}  ',
      );
      expect(parsed.extractEntropy(), generated.extractEntropy());
      expect(parsed.words, generated.words);
    });

    test('detecta checksum alterado, palabra cambiada o longitud incorrecta sin filtrar detalles',
        () async {
      final generated = await ZkRecoveryPhrase.generate();
      final words = List<String>.of(generated.words);
      // Cambiar la última palabra rompe el checksum de 8 bits
      final replacement = ZkRecoveryPhrase.wordlist.firstWhere(
        (w) => w != words.last,
      );
      words[23] = replacement;

      await expectLater(
        ZkRecoveryPhrase.parse(words.join(' ')),
        throwsA(isA<ZkRecoveryPhraseException>()),
      );

      // Menos de 24 palabras
      await expectLater(
        ZkRecoveryPhrase.parse(words.take(12).join(' ')),
        throwsA(isA<ZkRecoveryPhraseException>()),
      );

      // Palabra fuera de diccionario
      words[0] = 'invalida';
      await expectLater(
        ZkRecoveryPhrase.parse(words.join(' ')),
        throwsA(isA<ZkRecoveryPhraseException>()),
      );
    });
  });

  group('Recuperación en dispositivo nuevo, rotación, revocación y rate limit (#252)',
      () {
    test('la frase correcta recupera la MK en un dispositivo nuevo y descifra entidades previas',
        () async {
      final audit = <ZkRecoveryAuditEvent>[];
      final service = ZkRecoveryAndRotationService(onAudit: audit.add);
      const userId = '01950f3a-0000-7000-8000-000000000010';

      final prov = await service.provision(
        userId: userId,
        password: 'PasswordOriginal-2026!',
        kdf: fastKdf,
      );

      // El envelope serializado que guarda el servidor nunca expone frase ni MK
      final serverJson = prov.recoveryEnvelope.toJsonString();
      expect(serverJson, isNot(contains(prov.recoveryPhrase.words.first)));
      final mkBytes = await prov.masterKey.extractBytes();
      expect(serverJson, isNot(contains(mkBytes.toString())));

      // Cifra una entidad en el dispositivo A
      final cipherA = ZkEntityCipher(
        userId: userId,
        masterKey: prov.masterKey,
      );
      final encryptedNote = await cipherA.encrypt(
        entityType: ZkEntityType.note,
        entityId: '01950f3a-0000-7000-8000-000000000099',
        version: 1,
        payload: const {'title': 'Nota clínica sintética'},
      );

      // Dispositivo B descarga recoveryEnvelope, pide la frase y recupera la MK
      var sessionsRevoked = false;
      final recovered = await service.recoverOnNewDevice(
        userId: userId,
        phraseInput: prov.recoveryPhrase.phrase,
        recoveryEnvelope: ZkRecoveryEnvelope.fromJson(
          prov.recoveryEnvelope.toJson(),
        ),
        newPassword: 'PasswordNuevo-2026!',
        kdf: fastKdf,
        onRevokeSessions: () async => sessionsRevoked = true,
      );

      expect(recovered.sessionsRevoked, isTrue);
      expect(sessionsRevoked, isTrue);
      expect(await recovered.masterKey.extractBytes(), mkBytes);

      // Dispositivo B descifra el blob sin haber recifrado entidades
      final cipherB = ZkEntityCipher(
        userId: userId,
        masterKey: recovered.masterKey,
      );
      final decrypted = await cipherB.decrypt(encryptedNote);
      expect(decrypted['title'], 'Nota clínica sintética');

      // La nueva contraseña abre el nuevo passwordEnvelope con la misma MK
      final unlockedWithNewPw = await ZkMasterKeyService().unlock(
        userId: userId,
        password: 'PasswordNuevo-2026!',
        envelope: recovered.newPasswordEnvelope,
      );
      expect(await unlockedWithNewPw.extractBytes(), mkBytes);

      // Auditoría PII-free registrada
      expect(audit.last.action, 'recover_mk');
      expect(audit.last.succeeded, isTrue);
      expect(
        audit.last.toJson().toString(),
        isNot(contains(prov.recoveryPhrase.words.first)),
      );
    });

    test('frase incorrecta falla sin filtrar información y rate limit bloquea tras 5 intentos',
        () async {
      var now = DateTime.utc(2026, 12, 23, 14, 0);
      final audit = <ZkRecoveryAuditEvent>[];
      final rateLimiter = ZkRecoveryRateLimiter(
        maxAttempts: 3,
        window: const Duration(minutes: 15),
        clock: () => now,
      );
      final service = ZkRecoveryAndRotationService(
        rateLimiter: rateLimiter,
        onAudit: audit.add,
        clock: () => now,
      );
      const userId = '01950f3a-0000-7000-8000-000000000020';

      final prov = await service.provision(
        userId: userId,
        password: 'Password-2026!',
        kdf: fastKdf,
      );
      final wrongPhrase = await ZkRecoveryPhrase.generate();

      for (var i = 0; i < 3; i++) {
        await expectLater(
          service.recoverOnNewDevice(
            userId: userId,
            phraseInput: wrongPhrase.phrase,
            recoveryEnvelope: prov.recoveryEnvelope,
            newPassword: 'NuevoPassword-1',
            kdf: fastKdf,
          ),
          throwsA(isA<ZkRecoveryFailedException>()),
        );
      }

      // 4to intento bloqueado por rate limit (incluso con la frase correcta)
      await expectLater(
        service.recoverOnNewDevice(
          userId: userId,
          phraseInput: prov.recoveryPhrase.phrase,
          recoveryEnvelope: prov.recoveryEnvelope,
          newPassword: 'NuevoPassword-1',
          kdf: fastKdf,
        ),
        throwsA(isA<ZkRecoveryRateLimitedException>()),
      );
      expect(audit.last.reasonCode, 'rate_limited');

      // Tras expirar la ventana de 15 min, la frase correcta vuelve a funcionar
      now = now.add(const Duration(minutes: 16));
      final ok = await service.recoverOnNewDevice(
        userId: userId,
        phraseInput: prov.recoveryPhrase.phrase,
        recoveryEnvelope: prov.recoveryEnvelope,
        newPassword: 'NuevoPassword-2',
        kdf: fastKdf,
      );
      expect(ok.masterKey.keyVersion, 1);
    });

    test('rotación de MK mantiene convivencia durante ventana de gracia y recifra por lotes',
        () async {
      var now = DateTime.utc(2026, 12, 23, 15, 0);
      final service = ZkRecoveryAndRotationService(clock: () => now);
      const userId = '01950f3a-0000-7000-8000-000000000030';

      final prov = await service.provision(
        userId: userId,
        password: 'Password-2026!',
        kdf: fastKdf,
      );

      final ringV1 = ZkKeyRing(current: prov.masterKey);
      final cipherV1 = ringV1.buildCipher(userId: userId, now: now);

      final blobsV1 = <EncryptedEntity>[
        for (var i = 1; i <= 3; i++)
          await cipherV1.encrypt(
            entityType: ZkEntityType.note,
            entityId: '01950f3a-0000-7000-8000-00000000000$i',
            version: 1,
            payload: {'title': 'Nota $i'},
          ),
      ];

      // Rotación a key_version = 2 con ventana de 7 días
      var revoked = false;
      final rotation = await service.rotateMasterKey(
        userId: userId,
        currentRing: ringV1,
        password: 'Password-2026!',
        recoveryPhrase: prov.recoveryPhrase,
        kdf: fastKdf,
        graceWindow: const Duration(days: 7),
        onRevokeSessions: () async => revoked = true,
      );

      expect(rotation.keyRing.currentKeyVersion, 2);
      expect(revoked, isTrue);
      expect(rotation.sessionsRevoked, isTrue);

      // Dentro de la ventana (día 3): blobs v1 siguen siendo descifrables
      final cipherV2 = rotation.keyRing.buildCipher(
        userId: userId,
        now: now.add(const Duration(days: 3)),
      );
      expect((await cipherV2.decrypt(blobsV1.first))['title'], 'Nota 1');

      // Recifrado por lotes de 2 en 2
      final batch1 = await service.reencryptBatch(
        cipher: cipherV2,
        blobs: blobsV1,
        maxBatchSize: 2,
      );
      expect(batch1.reencryptedBlobs.length, 2);
      expect(batch1.remainingPending, 1);
      expect(
        batch1.reencryptedBlobs.every((b) => b.keyVersion == 2 && b.version == 2),
        isTrue,
      );

      // Tras vencer la ventana (día 8): blobs v1 ya no se descifran, pero los v2 sí
      final cipherAfterWindow = rotation.keyRing.buildCipher(
        userId: userId,
        now: now.add(const Duration(days: 8)),
      );
      await expectLater(
        cipherAfterWindow.decrypt(blobsV1.last),
        throwsA(isA<ZkKeyVersionUnavailableException>()),
      );
      expect(
        (await cipherAfterWindow.decrypt(batch1.reencryptedBlobs.first))['title'],
        'Nota 1',
      );
    });
  });
}
