import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'zk_aad.dart';
import 'zk_entity_type.dart';
import 'zk_exceptions.dart';
import 'zk_master_key.dart';
import 'zk_nonce_tracker.dart';
import 'zk_random.dart';

const int _kEntityIvLength = 12;

/// Blob cifrado que el servidor puede almacenar sin poder leer su contenido.
///
/// Metadatos mínimos: tipo, id opaco, versión, `key_version`, tamaño y fechas.
/// Nunca incluye título, texto clínico ni claves.
class EncryptedEntity {
  EncryptedEntity({
    required this.entityType,
    required this.entityId,
    required this.version,
    required this.keyVersion,
    required this.iv,
    required this.ciphertext,
    required this.authTag,
    required this.updatedAt,
    this.deletedAt,
  }) {
    if (entityId.trim().isEmpty) {
      throw const ZkFormatException('entity_id no puede estar vacío.');
    }
    if (version <= 0) {
      throw ZkFormatException('version inválido: $version.');
    }
    if (keyVersion <= 0) {
      throw ZkFormatException('key_version inválido: $keyVersion.');
    }
    if (iv.length != _kEntityIvLength) {
      throw ZkFormatException('IV inválido: ${iv.length} bytes.');
    }
    if (authTag.length != 16) {
      throw ZkFormatException('auth_tag inválido: ${authTag.length} bytes.');
    }
  }

  final ZkEntityType entityType;
  final String entityId;
  final int version;
  final int keyVersion;
  final Uint8List iv;
  final Uint8List ciphertext;
  final Uint8List authTag;
  final DateTime updatedAt;
  final DateTime? deletedAt;

  int get sizeBytes => ciphertext.length;

  Map<String, dynamic> toJson() => {
        'entity_type': entityType.wireName,
        'entity_id': entityId,
        'version': version,
        'key_version': keyVersion,
        'iv': base64Encode(iv),
        'ciphertext': base64Encode(ciphertext),
        'auth_tag': base64Encode(authTag),
        'size_bytes': sizeBytes,
        'updated_at': updatedAt.toUtc().toIso8601String(),
        if (deletedAt != null)
          'deleted_at': deletedAt!.toUtc().toIso8601String(),
      };

  factory EncryptedEntity.fromJson(Map<String, dynamic> json) {
    final entityType = ZkEntityType.tryParse(json['entity_type'] as String?);
    if (entityType == null) {
      throw ZkFormatException(
        'entity_type inválido: "${json['entity_type']}".',
      );
    }
    final entityId = (json['entity_id'] as String? ?? '').trim();
    final version = json['version'];
    final keyVersion = json['key_version'];
    if (version is! int || keyVersion is! int) {
      throw const ZkFormatException(
        'version y key_version deben ser enteros.',
      );
    }
    final iv = _readBase64(json['iv'], 'iv', _kEntityIvLength);
    final authTag = _readBase64(json['auth_tag'], 'auth_tag', 16);
    final rawCiphertext = json['ciphertext'];
    if (rawCiphertext is! String) {
      throw const ZkFormatException('ciphertext es obligatorio.');
    }
    final ciphertext = _tryBase64Decode(rawCiphertext, 'ciphertext');
    if (ciphertext.isEmpty) {
      throw const ZkFormatException('ciphertext no puede estar vacío.');
    }
    final sizeBytes = json['size_bytes'];
    if (sizeBytes != null && sizeBytes != ciphertext.length) {
      throw const ZkFormatException(
        'size_bytes no coincide con el tamaño del ciphertext.',
      );
    }
    final rawUpdatedAt = json['updated_at'];
    if (rawUpdatedAt is! String || rawUpdatedAt.trim().isEmpty) {
      throw const ZkFormatException('updated_at es obligatorio.');
    }
    final updatedAt = DateTime.tryParse(rawUpdatedAt)?.toUtc();
    if (updatedAt == null) {
      throw const ZkFormatException('updated_at no es una fecha ISO-8601.');
    }
    final rawDeletedAt = json['deleted_at'];
    DateTime? deletedAt;
    if (rawDeletedAt != null) {
      if (rawDeletedAt is! String || rawDeletedAt.trim().isEmpty) {
        throw const ZkFormatException('deleted_at debe ser ISO-8601 o null.');
      }
      deletedAt = DateTime.tryParse(rawDeletedAt)?.toUtc();
      if (deletedAt == null) {
        throw const ZkFormatException('deleted_at no es una fecha ISO-8601.');
      }
    }

    return EncryptedEntity(
      entityType: entityType,
      entityId: entityId,
      version: version,
      keyVersion: keyVersion,
      iv: iv,
      ciphertext: ciphertext,
      authTag: authTag,
      updatedAt: updatedAt,
      deletedAt: deletedAt,
    );
  }

  @override
  String toString() =>
      'EncryptedEntity(type: ${entityType.wireName}, id: $entityId, '
      'version: $version, keyVersion: $keyVersion, bytes: $sizeBytes)';
}

/// Cifra y descifra payloads JSON de entidades clínicas.
///
/// - Clave por entidad: `HKDF-SHA256(MK, salt=user_id, info=entity_type || 0x00 || entity_id)`.
/// - AES-256-GCM con IV aleatorio de 96 bits y tag de 128 bits.
/// - AAD: `user_id | entity_type | entity_id | version | key_version`.
class ZkEntityCipher {
  ZkEntityCipher({
    required this.userId,
    required ZkMasterKey masterKey,
    Map<int, ZkMasterKey> previousMasterKeys = const {},
    ZkSecureRandom? random,
    this.nonceTracker,
  })  : _masterKey = masterKey,
        _random = random ?? SystemZkSecureRandom(),
        _keys = <int, ZkMasterKey>{
          masterKey.keyVersion: masterKey,
          ...previousMasterKeys,
        } {
    if (userId.trim().isEmpty) {
      throw ArgumentError.value(userId, 'userId', 'No puede estar vacío.');
    }
  }

  final String userId;
  final ZkMasterKey _masterKey;
  final Map<int, ZkMasterKey> _keys;
  final ZkSecureRandom _random;
  final ZkNonceTracker? nonceTracker;
  final AesGcm _aesGcm = AesGcm.with256bits();

  int get currentKeyVersion => _masterKey.keyVersion;

  /// Cifra un payload JSON ya serializable.
  Future<EncryptedEntity> encrypt({
    required ZkEntityType entityType,
    required String entityId,
    required int version,
    required Map<String, dynamic> payload,
    DateTime? updatedAt,
    DateTime? deletedAt,
  }) async {
    if (entityId.trim().isEmpty) {
      throw const ZkInvalidEntityException('entity_id no puede estar vacío.');
    }
    if (version <= 0) {
      throw ZkInvalidEntityException('version inválido: $version.');
    }

    final aad = ZkAad.entity(
      userId: userId,
      entityType: entityType,
      entityId: entityId,
      version: version,
      keyVersion: _masterKey.keyVersion,
    );
    final entityKey = await _deriveEntityKey(
      masterKey: _masterKey,
      entityType: entityType,
      entityId: entityId,
    );
    final iv = _random.nextBytes(_kEntityIvLength);
    nonceTracker?.register(
      ZkAad.entityKeyId(
        entityType: entityType,
        entityId: entityId,
        keyVersion: _masterKey.keyVersion,
      ),
      iv,
    );

    final clear = Uint8List.fromList(
      utf8.encode(zkCanonicalJsonEncode(payload)),
    );
    try {
      final box = await _aesGcm.encrypt(
        clear,
        secretKey: entityKey,
        nonce: iv,
        aad: aad,
      );
      return EncryptedEntity(
        entityType: entityType,
        entityId: entityId,
        version: version,
        keyVersion: _masterKey.keyVersion,
        iv: Uint8List.fromList(box.nonce),
        ciphertext: Uint8List.fromList(box.cipherText),
        authTag: Uint8List.fromList(box.mac.bytes),
        updatedAt: (updatedAt ?? DateTime.now()).toUtc(),
        deletedAt: deletedAt?.toUtc(),
      );
    } finally {
      clear.fillRange(0, clear.length, 0);
      entityKey.destroy();
    }
  }

  /// Descifra un blob y devuelve su payload JSON.
  ///
  /// Falla si el blob fue movido de usuario, entidad, versión, `key_version`
  /// o si el ciphertext/tag fue alterado.
  Future<Map<String, dynamic>> decrypt(EncryptedEntity blob) async {
    final masterKey = _keys[blob.keyVersion];
    if (masterKey == null) {
      throw ZkKeyVersionUnavailableException(blob.keyVersion);
    }
    final aad = ZkAad.entity(
      userId: userId,
      entityType: blob.entityType,
      entityId: blob.entityId,
      version: blob.version,
      keyVersion: blob.keyVersion,
    );
    final entityKey = await _deriveEntityKey(
      masterKey: masterKey,
      entityType: blob.entityType,
      entityId: blob.entityId,
    );
    final box = SecretBox(
      blob.ciphertext,
      nonce: blob.iv,
      mac: Mac(blob.authTag),
    );

    List<int>? clear;
    try {
      clear = await _aesGcm.decrypt(
        box,
        secretKey: entityKey,
        aad: aad,
      );
      final decoded = jsonDecode(utf8.decode(clear));
      if (decoded is! Map<String, dynamic>) {
        throw const ZkFormatException(
          'El payload descifrado no es un objeto JSON.',
        );
      }
      return decoded;
    } on SecretBoxAuthenticationError {
      throw const ZkAuthenticationException(
        'No se pudo autenticar el blob (AAD, clave o ciphertext incorrectos).',
      );
    } on FormatException {
      throw const ZkFormatException('El payload descifrado no es JSON válido.');
    } finally {
      if (clear != null) {
        clear.fillRange(0, clear.length, 0);
      }
      entityKey.destroy();
    }
  }

  Future<SecretKey> _deriveEntityKey({
    required ZkMasterKey masterKey,
    required ZkEntityType entityType,
    required String entityId,
  }) async {
    final info = <int>[
      ...utf8.encode(entityType.wireName),
      0,
      ...utf8.encode(entityId),
    ];
    final hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
    return hkdf.deriveKey(
      secretKey: masterKey.secretKey,
      nonce: utf8.encode(userId),
      info: info,
    );
  }
}

/// Serialización JSON canónica: claves de mapas ordenadas en todos los niveles.
///
/// El mismo payload produce los mismos bytes antes de cifrar, lo que facilita
/// tests de vectores y auditoría sin depender del orden de inserción.
String zkCanonicalJsonEncode(Object? value) => jsonEncode(_canonicalize(value));

Object? _canonicalize(Object? value) {
  if (value is Map) {
    final entries = value.entries.toList()
      ..sort((a, b) => a.key.toString().compareTo(b.key.toString()));
    return <String, dynamic>{
      for (final entry in entries)
        entry.key.toString(): _canonicalize(entry.value),
    };
  }
  if (value is List) {
    return value.map(_canonicalize).toList(growable: false);
  }
  return value;
}

Uint8List _readBase64(Object? raw, String field, int expectedLength) {
  if (raw is! String) {
    throw ZkFormatException('$field es obligatorio.');
  }
  final bytes = _tryBase64Decode(raw, field);
  if (bytes.length != expectedLength) {
    throw ZkFormatException(
      '$field tiene ${bytes.length} bytes; se esperaban $expectedLength.',
    );
  }
  return bytes;
}

Uint8List _tryBase64Decode(String raw, String field) {
  try {
    return Uint8List.fromList(base64Decode(raw));
  } on FormatException {
    throw ZkFormatException('$field no es base64 válido.');
  }
}
