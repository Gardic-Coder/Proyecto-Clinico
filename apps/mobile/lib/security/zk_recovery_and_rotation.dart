import 'dart:convert';

import 'zk_aad.dart';
import 'zk_entity_cipher.dart';
import 'zk_entity_type.dart';
import 'zk_exceptions.dart';
import 'zk_kdf.dart';
import 'zk_master_key.dart';
import 'zk_nonce_tracker.dart';
import 'zk_random.dart';
import 'zk_recovery_phrase.dart';

/// Blob publicable en servidor que envuelve la MK con la clave de recuperación.
///
/// El servidor nunca recibe la frase ni la MK en claro: únicamente almacena
/// `wrapped_mk_recovery`, `key_version`, `wordlist_version` y un blob centinela
/// cifrado con la propia MK para verificar la recuperación en un dispositivo nuevo.
class ZkRecoveryEnvelope {
  ZkRecoveryEnvelope({
    required this.keyVersion,
    required this.wrappedMasterKey,
    this.wordlistVersion = ZkRecoveryPhrase.wordlistVersion,
    this.verificationBlob,
  }) {
    if (keyVersion <= 0) {
      throw ZkFormatException('key_version inválido: $keyVersion.');
    }
  }

  final int keyVersion;
  final ZkWrappedKey wrappedMasterKey;
  final String wordlistVersion;
  final EncryptedEntity? verificationBlob;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'key_version': keyVersion,
        'wordlist_version': wordlistVersion,
        'wrapped_mk_recovery': wrappedMasterKey.toJson(),
        if (verificationBlob != null)
          'verification_blob': verificationBlob!.toJson(),
      };

  factory ZkRecoveryEnvelope.fromJson(Map<String, dynamic> json) {
    final kv = json['key_version'];
    if (kv is! int || kv <= 0) {
      throw ZkFormatException('recovery.key_version inválido: $kv.');
    }
    final rawWrapped = json['wrapped_mk_recovery'];
    if (rawWrapped is! Map) {
      throw const ZkFormatException('Falta wrapped_mk_recovery.');
    }
    final rawVerify = json['verification_blob'];
    return ZkRecoveryEnvelope(
      keyVersion: kv,
      wordlistVersion: (json['wordlist_version'] as String?) ??
          ZkRecoveryPhrase.wordlistVersion,
      wrappedMasterKey:
          ZkWrappedKey.fromJson(Map<String, dynamic>.from(rawWrapped)),
      verificationBlob: rawVerify is Map
          ? EncryptedEntity.fromJson(Map<String, dynamic>.from(rawVerify))
          : null,
    );
  }

  String toJsonString() => jsonEncode(toJson());

  @override
  String toString() =>
      'ZkRecoveryEnvelope(keyVersion: $keyVersion, wordlist: $wordlistVersion)';
}

/// Evento de auditoría PII-free de intentos de recuperación y rotación (#252).
class ZkRecoveryAuditEvent {
  const ZkRecoveryAuditEvent({
    required this.userId,
    required this.action,
    required this.succeeded,
    required this.occurredAt,
    this.reasonCode,
    this.keyVersion,
  });

  final String userId;
  final String action;
  final bool succeeded;
  final DateTime occurredAt;
  final String? reasonCode;
  final int? keyVersion;

  Map<String, Object?> toJson() => <String, Object?>{
        'user_id': userId,
        'action': action,
        'succeeded': succeeded,
        'occurred_at': occurredAt.toUtc().toIso8601String(),
        if (reasonCode != null) 'reason_code': reasonCode,
        if (keyVersion != null) 'key_version': keyVersion,
      };
}

typedef ZkRecoveryAuditSink = void Function(ZkRecoveryAuditEvent event);

/// Limitador de tasa en ventana deslizante para intentos de recuperación (#252).
class ZkRecoveryRateLimiter {
  ZkRecoveryRateLimiter({
    this.maxAttempts = 5,
    this.window = const Duration(minutes: 15),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final int maxAttempts;
  final Duration window;
  final DateTime Function() _clock;
  final Map<String, List<DateTime>> _attempts = <String, List<DateTime>>{};

  /// Lanza [ZkRecoveryRateLimitedException] si [userId] agotó los intentos.
  void checkAllowed(String userId) {
    final now = _clock();
    final history = _prune(userId, now);
    if (history.length >= maxAttempts) {
      final oldest = history.first;
      final retryAfter = window - now.difference(oldest);
      throw ZkRecoveryRateLimitedException(
        retryAfter.isNegative ? Duration.zero : retryAfter,
      );
    }
  }

  void recordFailure(String userId) {
    final now = _clock();
    final history = _prune(userId, now);
    history.add(now);
    _attempts[userId] = history;
  }

  void recordSuccess(String userId) {
    _attempts.remove(userId);
  }

  int remainingAttempts(String userId) {
    final count = _prune(userId, _clock()).length;
    return (maxAttempts - count).clamp(0, maxAttempts);
  }

  List<DateTime> _prune(String userId, DateTime now) {
    final cutoff = now.subtract(window);
    final list = _attempts[userId] ?? <DateTime>[];
    list.removeWhere((t) => t.isBefore(cutoff));
    return list;
  }
}

/// Entrada histórica de una MK anterior durante la ventana de convivencia.
class ZkHistoricalMasterKey {
  const ZkHistoricalMasterKey({
    required this.masterKey,
    required this.expiresAt,
  });

  final ZkMasterKey masterKey;
  final DateTime expiresAt;

  bool isActiveAt(DateTime now) => !now.isAfter(expiresAt);
}

/// Anillo de claves maestras con versión activa y claves anteriores con ventana
/// de gracia definida para convivencia durante rotación (#252).
class ZkKeyRing {
  ZkKeyRing({
    required this.current,
    Map<int, ZkHistoricalMasterKey> previous = const {},
  }) : _previous = Map<int, ZkHistoricalMasterKey>.from(previous);

  final ZkMasterKey current;
  final Map<int, ZkHistoricalMasterKey> _previous;

  int get currentKeyVersion => current.keyVersion;

  /// Devuelve las claves anteriores aún vigentes en [now] para [ZkEntityCipher].
  Map<int, ZkMasterKey> activePreviousKeysAt(DateTime now) => <int, ZkMasterKey>{
        for (final entry in _previous.entries)
          if (entry.value.isActiveAt(now)) entry.key: entry.value.masterKey,
      };

  /// Construye un [ZkEntityCipher] capaz de cifrar con `current` y descifrar
  /// blobs de versiones anteriores dentro de su ventana de gracia.
  ZkEntityCipher buildCipher({
    required String userId,
    DateTime? now,
    ZkSecureRandom? random,
    ZkNonceTracker? nonceTracker,
  }) =>
      ZkEntityCipher(
        userId: userId,
        masterKey: current,
        previousMasterKeys: activePreviousKeysAt(now ?? DateTime.now()),
        random: random,
        nonceTracker: nonceTracker,
      );

  /// Destruye todas las MK en memoria (actual y anteriores).
  void destroyAll() {
    current.destroy();
    for (final entry in _previous.values) {
      entry.masterKey.destroy();
    }
    _previous.clear();
  }
}

/// Resultado completo al aprovisionar cuenta ZK con frase de recuperación (#252).
class ZkRecoveryProvisioning {
  const ZkRecoveryProvisioning({
    required this.masterKey,
    required this.passwordEnvelope,
    required this.recoveryEnvelope,
    required this.recoveryPhrase,
  });

  final ZkMasterKey masterKey;
  final ZkMasterKeyEnvelope passwordEnvelope;
  final ZkRecoveryEnvelope recoveryEnvelope;
  final ZkRecoveryPhrase recoveryPhrase;
}

/// Resultado de recuperar la MK en un dispositivo nuevo.
class ZkDeviceRecoveryResult {
  const ZkDeviceRecoveryResult({
    required this.masterKey,
    required this.newPasswordEnvelope,
    required this.sessionsRevoked,
  });

  final ZkMasterKey masterKey;
  final ZkMasterKeyEnvelope newPasswordEnvelope;
  final bool sessionsRevoked;
}

/// Resultado de rotar la MK a `key_version + 1`.
class ZkKeyRotationResult {
  const ZkKeyRotationResult({
    required this.keyRing,
    required this.passwordEnvelope,
    required this.recoveryEnvelope,
    required this.previousKeyExpiresAt,
    required this.sessionsRevoked,
  });

  final ZkKeyRing keyRing;
  final ZkMasterKeyEnvelope passwordEnvelope;
  final ZkRecoveryEnvelope recoveryEnvelope;
  final DateTime previousKeyExpiresAt;
  final bool sessionsRevoked;
}

/// Resultado de recifrado por lotes o perezoso tras una rotación de MK.
class ZkReencryptionBatchResult {
  const ZkReencryptionBatchResult({
    required this.reencryptedBlobs,
    required this.skippedUpToDate,
    required this.remainingPending,
  });

  final List<EncryptedEntity> reencryptedBlobs;
  final int skippedUpToDate;
  final int remainingPending;
}

/// Servicio de frase de recuperación, recuperación en dispositivo nuevo y
/// rotación de MK con `key_version` (#252).
class ZkRecoveryAndRotationService {
  ZkRecoveryAndRotationService({
    ZkSecureRandom? random,
    ZkKeyWrapper? keyWrapper,
    ZkRecoveryRateLimiter? rateLimiter,
    this.onAudit,
    DateTime Function()? clock,
  })  : _random = random ?? SystemZkSecureRandom(),
        _wrapper = keyWrapper ??
            ZkKeyWrapper(random: random, nonceTracker: ZkNonceTracker()),
        _rateLimiter = rateLimiter ?? ZkRecoveryRateLimiter(clock: clock),
        _clock = clock ?? DateTime.now;

  static const String _sentinelEntityId = '01950f3a-0000-7000-8000-000000000000';

  final ZkSecureRandom _random;
  final ZkKeyWrapper _wrapper;
  final ZkRecoveryRateLimiter _rateLimiter;
  final ZkRecoveryAuditSink? onAudit;
  final DateTime Function() _clock;

  /// Aprovisiona una cuenta ZK con MK + envelope por contraseña + frase de
  /// recuperación de 24 palabras + envelope de recuperación con centinela.
  Future<ZkRecoveryProvisioning> provision({
    required String userId,
    required String password,
    ZkKdfParameters kdf = ZkKdfParameters.argon2idV1,
  }) async {
    final mkService =
        ZkMasterKeyService(random: _random, keyWrapper: _wrapper);
    final base = await mkService.provision(
      userId: userId,
      password: password,
      kdf: kdf,
    );
    final phrase = await ZkRecoveryPhrase.generate(random: _random);
    final recoveryEnvelope = await _wrapForRecovery(
      userId: userId,
      masterKey: base.masterKey,
      phrase: phrase,
    );
    _audit(
      userId: userId,
      action: 'provision_recovery',
      succeeded: true,
      keyVersion: base.masterKey.keyVersion,
    );
    return ZkRecoveryProvisioning(
      masterKey: base.masterKey,
      passwordEnvelope: base.envelope,
      recoveryEnvelope: recoveryEnvelope,
      recoveryPhrase: phrase,
    );
  }

  /// Recupera la MK en un dispositivo nuevo a partir del blob envuelto del
  /// servidor y la frase de 24 palabras.
  ///
  /// - Aplica rate limit y auditoría PII-free.
  /// - Verifica la MK contra `verificationBlob` antes de aceptarla.
  /// - Re-envuelve la MK con [newPassword] sin recifrar entidades.
  /// - Revoca sesiones/dispositivos previos mediante [onRevokeSessions].
  Future<ZkDeviceRecoveryResult> recoverOnNewDevice({
    required String userId,
    required String phraseInput,
    required ZkRecoveryEnvelope recoveryEnvelope,
    required String newPassword,
    ZkKdfParameters kdf = ZkKdfParameters.argon2idV1,
    Future<void> Function()? onRevokeSessions,
  }) async {
    try {
      _rateLimiter.checkAllowed(userId);
    } on ZkRecoveryRateLimitedException {
      _audit(
        userId: userId,
        action: 'recover_mk',
        succeeded: false,
        reasonCode: 'rate_limited',
        keyVersion: recoveryEnvelope.keyVersion,
      );
      rethrow;
    }

    final ZkRecoveryPhrase phrase;
    try {
      phrase = await ZkRecoveryPhrase.parse(phraseInput);
    } on ZkRecoveryPhraseException {
      _rateLimiter.recordFailure(userId);
      _audit(
        userId: userId,
        action: 'recover_mk',
        succeeded: false,
        reasonCode: 'invalid_phrase',
        keyVersion: recoveryEnvelope.keyVersion,
      );
      throw const ZkRecoveryFailedException();
    }

    final recoveryKey = await phrase.deriveRecoveryKey(userId: userId);
    ZkMasterKey? recovered;
    try {
      final secretKey = await _wrapper.unwrap(
        wrapped: recoveryEnvelope.wrappedMasterKey,
        wrappingKey: recoveryKey,
        aad: ZkAad.masterKeyWrap(
          userId: userId,
          keyVersion: recoveryEnvelope.keyVersion,
          context: 'recovery',
        ),
      );
      recovered = ZkMasterKey.fromBytes(
        await secretKey.extractBytes(),
        keyVersion: recoveryEnvelope.keyVersion,
      );
      secretKey.destroy();

      if (recoveryEnvelope.verificationBlob != null) {
        final cipher = ZkEntityCipher(
          userId: userId,
          masterKey: recovered,
          random: _random,
        );
        final sentinel = await cipher.decrypt(recoveryEnvelope.verificationBlob!);
        if (sentinel['sentinel'] != 'mednexo-mk-verify-v1' ||
            sentinel['key_version'] != recoveryEnvelope.keyVersion) {
          throw const ZkRecoveryFailedException();
        }
      }

      // Re-envuelve la MK recuperada con la nueva contraseña sin tocar blobs.
      final newPasswordEnvelope = await _wrapWithPassword(
        userId: userId,
        masterKey: recovered,
        password: newPassword,
        kdf: kdf,
      );

      var revoked = false;
      if (onRevokeSessions != null) {
        await onRevokeSessions();
        revoked = true;
      }

      _rateLimiter.recordSuccess(userId);
      _audit(
        userId: userId,
        action: 'recover_mk',
        succeeded: true,
        keyVersion: recovered.keyVersion,
      );

      return ZkDeviceRecoveryResult(
        masterKey: recovered,
        newPasswordEnvelope: newPasswordEnvelope,
        sessionsRevoked: revoked,
      );
    } catch (e) {
      recovered?.destroy();
      _rateLimiter.recordFailure(userId);
      _audit(
        userId: userId,
        action: 'recover_mk',
        succeeded: false,
        reasonCode: 'unwrap_failed',
        keyVersion: recoveryEnvelope.keyVersion,
      );
      if (e is ZkRecoveryFailedException) rethrow;
      throw const ZkRecoveryFailedException();
    } finally {
      recoveryKey.destroy();
      phrase.destroy();
    }
  }

  /// Rota la MK a `key_version + 1` manteniendo acceso a la MK anterior durante
  /// [graceWindow] para recifrado perezoso o por lotes.
  Future<ZkKeyRotationResult> rotateMasterKey({
    required String userId,
    required ZkKeyRing currentRing,
    required String password,
    required ZkRecoveryPhrase recoveryPhrase,
    ZkKdfParameters kdf = ZkKdfParameters.argon2idV1,
    Duration graceWindow = const Duration(days: 30),
    Future<void> Function()? onRevokeSessions,
  }) async {
    final now = _clock();
    final nextVersion = currentRing.currentKeyVersion + 1;
    final nextMk = ZkMasterKey.generate(
      random: _random,
      keyVersion: nextVersion,
    );

    final passwordEnvelope = await _wrapWithPassword(
      userId: userId,
      masterKey: nextMk,
      password: password,
      kdf: kdf,
    );
    final recoveryEnvelope = await _wrapForRecovery(
      userId: userId,
      masterKey: nextMk,
      phrase: recoveryPhrase,
    );

    final expiresAt = now.add(graceWindow);
    final nextPrevious = <int, ZkHistoricalMasterKey>{
      for (final entry in currentRing.activePreviousKeysAt(now).entries)
        entry.key: ZkHistoricalMasterKey(
          masterKey: entry.value,
          expiresAt: expiresAt,
        ),
      currentRing.currentKeyVersion: ZkHistoricalMasterKey(
        masterKey: currentRing.current,
        expiresAt: expiresAt,
      ),
    };

    var revoked = false;
    if (onRevokeSessions != null) {
      await onRevokeSessions();
      revoked = true;
    }

    _audit(
      userId: userId,
      action: 'rotate_mk',
      succeeded: true,
      keyVersion: nextVersion,
    );

    return ZkKeyRotationResult(
      keyRing: ZkKeyRing(current: nextMk, previous: nextPrevious),
      passwordEnvelope: passwordEnvelope,
      recoveryEnvelope: recoveryEnvelope,
      previousKeyExpiresAt: expiresAt,
      sessionsRevoked: revoked,
    );
  }

  /// Recifra de forma perezosa o por lotes hasta [maxBatchSize] blobs que
  /// sigan en una `key_version` anterior hacia `cipher.currentKeyVersion`.
  Future<ZkReencryptionBatchResult> reencryptBatch({
    required ZkEntityCipher cipher,
    required List<EncryptedEntity> blobs,
    int maxBatchSize = 50,
  }) async {
    final reencrypted = <EncryptedEntity>[];
    var skipped = 0;
    var pending = 0;

    for (final blob in blobs) {
      if (blob.keyVersion == cipher.currentKeyVersion) {
        skipped++;
        continue;
      }
      if (reencrypted.length >= maxBatchSize) {
        pending++;
        continue;
      }
      final plaintext = await cipher.decrypt(blob);
      final updated = await cipher.encrypt(
        entityType: blob.entityType,
        entityId: blob.entityId,
        version: blob.version + 1,
        payload: plaintext,
        updatedAt: _clock(),
        deletedAt: blob.deletedAt,
      );
      reencrypted.add(updated);
    }

    return ZkReencryptionBatchResult(
      reencryptedBlobs: List<EncryptedEntity>.unmodifiable(reencrypted),
      skippedUpToDate: skipped,
      remainingPending: pending,
    );
  }

  Future<ZkRecoveryEnvelope> _wrapForRecovery({
    required String userId,
    required ZkMasterKey masterKey,
    required ZkRecoveryPhrase phrase,
  }) async {
    final recoveryKey = await phrase.deriveRecoveryKey(userId: userId);
    final ZkWrappedKey wrapped;
    try {
      wrapped = await _wrapper.wrap(
        key: masterKey.secretKey,
        wrappingKey: recoveryKey,
        aad: ZkAad.masterKeyWrap(
          userId: userId,
          keyVersion: masterKey.keyVersion,
          context: 'recovery',
        ),
        nonceKeyId: 'mk-recovery-wrap|${masterKey.keyVersion}|$userId',
      );
    } finally {
      recoveryKey.destroy();
    }

    final cipher = ZkEntityCipher(
      userId: userId,
      masterKey: masterKey,
      random: _random,
    );
    final verificationBlob = await cipher.encrypt(
      entityType: ZkEntityType.template,
      entityId: _sentinelEntityId,
      version: 1,
      payload: <String, dynamic>{
        'sentinel': 'mednexo-mk-verify-v1',
        'key_version': masterKey.keyVersion,
      },
      updatedAt: _clock(),
    );

    return ZkRecoveryEnvelope(
      keyVersion: masterKey.keyVersion,
      wrappedMasterKey: wrapped,
      verificationBlob: verificationBlob,
    );
  }

  Future<ZkMasterKeyEnvelope> _wrapWithPassword({
    required String userId,
    required ZkMasterKey masterKey,
    required String password,
    required ZkKdfParameters kdf,
  }) async {
    kdf.validate();
    final salt = _random.nextBytes(kdf.saltLength);
    final kek = await ZkKdf.deriveKek(
      password: password,
      salt: salt,
      parameters: kdf,
    );
    final ZkWrappedKey wrapped;
    try {
      wrapped = await _wrapper.wrap(
        key: masterKey.secretKey,
        wrappingKey: kek,
        aad: ZkAad.masterKeyWrap(
          userId: userId,
          keyVersion: masterKey.keyVersion,
          context: 'password',
        ),
        nonceKeyId: 'mk-pw-wrap|${masterKey.keyVersion}|$userId',
      );
    } finally {
      kek.destroy();
    }
    return ZkMasterKeyEnvelope(
      kdf: kdf,
      salt: salt,
      keyVersion: masterKey.keyVersion,
      wrappedMasterKey: wrapped,
    );
  }

  void _audit({
    required String userId,
    required String action,
    required bool succeeded,
    String? reasonCode,
    int? keyVersion,
  }) {
    try {
      onAudit?.call(
        ZkRecoveryAuditEvent(
          userId: userId,
          action: action,
          succeeded: succeeded,
          occurredAt: _clock(),
          reasonCode: reasonCode,
          keyVersion: keyVersion,
        ),
      );
    } catch (_) {}
  }
}
