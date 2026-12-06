import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'zk_aad.dart';
import 'zk_exceptions.dart';
import 'zk_kdf.dart';
import 'zk_nonce_tracker.dart';
import 'zk_random.dart';

const int _kMasterKeyLength = 32;
const int _kIvLength = 12;
const int _kTagLength = 16;

/// Clave maestra (MK) de 256 bits y su versión.
///
/// La MK solo existe en RAM y en forma envuelta. `toString` está redactado para
/// evitar que aparezca por accidente en logs o crash reports.
class ZkMasterKey {
  ZkMasterKey._(this._secretKey, this.keyVersion);

  factory ZkMasterKey.fromBytes(
    List<int> bytes, {
    required int keyVersion,
  }) {
    if (bytes.length != _kMasterKeyLength) {
      throw ZkFormatException(
        'La MK debe tener 256 bits (${bytes.length * 8} bits).',
      );
    }
    if (keyVersion <= 0) {
      throw ZkFormatException('key_version inválido: $keyVersion.');
    }
    return ZkMasterKey._(SecretKeyData(Uint8List.fromList(bytes)), keyVersion);
  }

  factory ZkMasterKey.generate({
    required ZkSecureRandom random,
    int keyVersion = 1,
  }) =>
      ZkMasterKey.fromBytes(
        random.nextBytes(_kMasterKeyLength),
        keyVersion: keyVersion,
      );

  final SecretKey _secretKey;
  final int keyVersion;

  SecretKey get secretKey => _secretKey;

  Future<Uint8List> extractBytes() async =>
      Uint8List.fromList(await _secretKey.extractBytes());

  /// Sobrescribe la MK en memoria. La instancia queda inutilizable.
  void destroy() => _secretKey.destroy();

  @override
  String toString() => 'ZkMasterKey(keyVersion: $keyVersion, bytes: <redacted>)';
}

/// Blob AES-256-GCM que envuelve una clave (MK) con otra (KEK).
class ZkWrappedKey {
  ZkWrappedKey({
    required this.iv,
    required this.ciphertext,
    required this.authTag,
  }) {
    if (iv.length != _kIvLength) {
      throw ZkFormatException('IV de wrap inválido: ${iv.length} bytes.');
    }
    if (authTag.length != _kTagLength) {
      throw ZkFormatException('Tag de wrap inválido: ${authTag.length} bytes.');
    }
  }

  final Uint8List iv;
  final Uint8List ciphertext;
  final Uint8List authTag;

  Map<String, dynamic> toJson() => {
        'iv': base64Encode(iv),
        'ciphertext': base64Encode(ciphertext),
        'auth_tag': base64Encode(authTag),
      };

  factory ZkWrappedKey.fromJson(Map<String, dynamic> json) {
    Uint8List readBytes(String key, int expectedLength) {
      final raw = json[key];
      if (raw is! String) {
        throw ZkFormatException('wrapped_mk.$key es obligatorio.');
      }
      final bytes = _tryBase64Decode(raw, 'wrapped_mk.$key');
      if (bytes.length != expectedLength) {
        throw ZkFormatException(
          'wrapped_mk.$key tiene ${bytes.length} bytes; '
          'se esperaban $expectedLength.',
        );
      }
      return bytes;
    }

    return ZkWrappedKey(
      iv: readBytes('iv', _kIvLength),
      ciphertext: readBytes('ciphertext', _kMasterKeyLength),
      authTag: readBytes('auth_tag', _kTagLength),
    );
  }

  @override
  String toString() => 'ZkWrappedKey(<ciphertext redacted>)';
}

/// Envelope versionado con lo necesario para recuperar la MK con contraseña.
///
/// El servidor puede almacenar este envelope: no contiene MK, KEK ni recovery
/// key en claro. El salt y los parámetros KDF no son secretos.
class ZkMasterKeyEnvelope {
  ZkMasterKeyEnvelope({
    required this.kdf,
    required this.salt,
    required this.keyVersion,
    required this.wrappedMasterKey,
  }) {
    kdf.validate();
    if (salt.length != kdf.saltLength) {
      throw ZkFormatException(
        'Salt de ${salt.length} bytes; se esperaban ${kdf.saltLength}.',
      );
    }
    if (keyVersion <= 0) {
      throw ZkFormatException('key_version inválido: $keyVersion.');
    }
  }

  final ZkKdfParameters kdf;
  final Uint8List salt;
  final int keyVersion;
  final ZkWrappedKey wrappedMasterKey;

  Map<String, dynamic> toJson() => {
        'kdf': kdf.toJson(),
        'salt': base64Encode(salt),
        'key_version': keyVersion,
        'wrapped_mk': wrappedMasterKey.toJson(),
      };

  factory ZkMasterKeyEnvelope.fromJson(Map<String, dynamic> json) {
    final rawKdf = json['kdf'];
    if (rawKdf is! Map) {
      throw const ZkFormatException('El envelope no contiene kdf.');
    }
    final rawSalt = json['salt'];
    if (rawSalt is! String) {
      throw const ZkFormatException('El envelope no contiene salt.');
    }
    final salt = _tryBase64Decode(rawSalt, 'salt');
    final keyVersion = json['key_version'];
    if (keyVersion is! int) {
      throw const ZkFormatException('El envelope no contiene key_version.');
    }
    final rawWrapped = json['wrapped_mk'];
    if (rawWrapped is! Map) {
      throw const ZkFormatException('El envelope no contiene wrapped_mk.');
    }

    return ZkMasterKeyEnvelope(
      kdf: ZkKdfParameters.fromJson(Map<String, dynamic>.from(rawKdf)),
      salt: salt,
      keyVersion: keyVersion,
      wrappedMasterKey: ZkWrappedKey.fromJson(
        Map<String, dynamic>.from(rawWrapped),
      ),
    );
  }

  String toJsonString() => jsonEncode(toJson());

  @override
  String toString() =>
      'ZkMasterKeyEnvelope(kdf: ${kdf.algorithm.wireName}, '
      'keyVersion: $keyVersion)';
}

/// Resultado de aprovisionar una cuenta: MK en RAM + envelope publicable.
class ZkMasterKeyProvisioning {
  const ZkMasterKeyProvisioning({
    required this.masterKey,
    required this.envelope,
  });

  final ZkMasterKey masterKey;
  final ZkMasterKeyEnvelope envelope;
}

/// Envuelve/desenvuelve claves con AES-256-GCM y AAD de dominio.
class ZkKeyWrapper {
  ZkKeyWrapper({
    ZkSecureRandom? random,
    this.nonceTracker,
  }) : _random = random ?? SystemZkSecureRandom();

  final ZkSecureRandom _random;
  final ZkNonceTracker? nonceTracker;
  final AesGcm _aesGcm = AesGcm.with256bits();

  Future<ZkWrappedKey> wrap({
    required SecretKey key,
    required SecretKey wrappingKey,
    required List<int> aad,
    required String nonceKeyId,
  }) async {
    final iv = _random.nextBytes(_kIvLength);
    nonceTracker?.register(nonceKeyId, iv);
    final clear = Uint8List.fromList(await key.extractBytes());
    final SecretBox box;
    try {
      box = await _aesGcm.encrypt(
        clear,
        secretKey: wrappingKey,
        nonce: iv,
        aad: aad,
      );
    } finally {
      clear.fillRange(0, clear.length, 0);
    }
    return ZkWrappedKey(
      iv: Uint8List.fromList(box.nonce),
      ciphertext: Uint8List.fromList(box.cipherText),
      authTag: Uint8List.fromList(box.mac.bytes),
    );
  }

  Future<SecretKey> unwrap({
    required ZkWrappedKey wrapped,
    required SecretKey wrappingKey,
    required List<int> aad,
  }) async {
    final box = SecretBox(
      wrapped.ciphertext,
      nonce: wrapped.iv,
      mac: Mac(wrapped.authTag),
    );
    try {
      final clear = await _aesGcm.decrypt(
        box,
        secretKey: wrappingKey,
        aad: aad,
      );
      try {
        return SecretKeyData(Uint8List.fromList(clear));
      } finally {
        clear.fillRange(0, clear.length, 0);
      }
    } on SecretBoxAuthenticationError {
      throw const ZkAuthenticationException(
        'No se pudo autenticar la clave envuelta (AAD, contraseña o blob '
        'incorrectos).',
      );
    }
  }
}

/// Aprovisiona, desbloquea y cambia la contraseña de la MK.
class ZkMasterKeyService {
  ZkMasterKeyService({
    ZkSecureRandom? random,
    ZkKeyWrapper? keyWrapper,
  })  : _random = random ?? SystemZkSecureRandom(),
        _wrapper = keyWrapper ??
            ZkKeyWrapper(
              random: random,
              nonceTracker: ZkNonceTracker(),
            );

  final ZkSecureRandom _random;
  final ZkKeyWrapper _wrapper;

  /// Genera salt, MK y el envelope envuelto con la KEK de la contraseña.
  Future<ZkMasterKeyProvisioning> provision({
    required String userId,
    required String password,
    ZkKdfParameters kdf = ZkKdfParameters.argon2idV1,
  }) async {
    kdf.validate();
    final salt = _random.nextBytes(kdf.saltLength);
    final masterKey = ZkMasterKey.generate(random: _random);
    final envelope = await _wrapMasterKey(
      userId: userId,
      password: password,
      kdf: kdf,
      salt: salt,
      masterKey: masterKey,
    );
    return ZkMasterKeyProvisioning(
      masterKey: masterKey,
      envelope: envelope,
    );
  }

  /// Deriva la KEK y desenvuelve la MK.
  Future<ZkMasterKey> unlock({
    required String userId,
    required String password,
    required ZkMasterKeyEnvelope envelope,
  }) async {
    final kek = await ZkKdf.deriveKek(
      password: password,
      salt: envelope.salt,
      parameters: envelope.kdf,
    );
    try {
      final secretKey = await _wrapper.unwrap(
        wrapped: envelope.wrappedMasterKey,
        wrappingKey: kek,
        aad: ZkAad.masterKeyWrap(
          userId: userId,
          keyVersion: envelope.keyVersion,
          context: 'password',
        ),
      );
      return ZkMasterKey._(secretKey, envelope.keyVersion);
    } on ZkAuthenticationException {
      throw const ZkWrongPasswordException();
    } finally {
      kek.destroy();
    }
  }

  /// Cambia la contraseña re-envolviendo la misma MK (sin recifrar entidades).
  Future<ZkMasterKeyEnvelope> changePassword({
    required String userId,
    required ZkMasterKeyEnvelope envelope,
    required String currentPassword,
    required String newPassword,
    ZkKdfParameters? newKdf,
  }) async {
    final masterKey = await unlock(
      userId: userId,
      password: currentPassword,
      envelope: envelope,
    );
    try {
      final kdf = newKdf ?? envelope.kdf;
      kdf.validate();
      final salt = _random.nextBytes(kdf.saltLength);
      return await _wrapMasterKey(
        userId: userId,
        password: newPassword,
        kdf: kdf,
        salt: salt,
        masterKey: masterKey,
      );
    } finally {
      masterKey.destroy();
    }
  }

  Future<ZkMasterKeyEnvelope> _wrapMasterKey({
    required String userId,
    required String password,
    required ZkKdfParameters kdf,
    required Uint8List salt,
    required ZkMasterKey masterKey,
  }) async {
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
        nonceKeyId: 'mk-wrap|${masterKey.keyVersion}|$userId',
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
}

Uint8List _tryBase64Decode(String raw, String field) {
  try {
    return base64Decode(raw);
  } on FormatException {
    throw ZkFormatException('$field no es base64 válido.');
  }
}
