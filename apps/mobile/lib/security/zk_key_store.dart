import 'dart:convert';

import '../storage/secure_key_value_store.dart';
import 'zk_exceptions.dart';
import 'zk_master_key.dart';

/// Custodia local del envelope de la MK.
///
/// En Android/iOS el backend es Keystore/Keychain (vía
/// [SecureKeyValueStore]). En web, #250/#266 deben sustituir el backend por
/// WebCrypto/IndexedDB no extraíble; este contrato permite hacerlo sin tocar
/// la jerarquía de claves.
abstract interface class ZkKeyStore {
  Future<void> save(String userId, ZkMasterKeyEnvelope envelope);

  Future<ZkMasterKeyEnvelope?> load(String userId);

  Future<void> delete(String userId);
}

/// Implementación sobre el almacén seguro del sistema.
class SecureZkKeyStore implements ZkKeyStore {
  SecureZkKeyStore({required this.secureStore});

  static const String keyPrefix = 'mednexo.zk.envelope.v1.';

  final SecureKeyValueStore secureStore;

  static String storageKeyFor(String userId) =>
      '$keyPrefix${base64Url.encode(utf8.encode(userId))}';

  @override
  Future<void> save(String userId, ZkMasterKeyEnvelope envelope) =>
      secureStore.write(storageKeyFor(userId), envelope.toJsonString());

  @override
  Future<ZkMasterKeyEnvelope?> load(String userId) async {
    final raw = await secureStore.read(storageKeyFor(userId));
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        throw const ZkFormatException(
          'El envelope almacenado no es un objeto JSON.',
        );
      }
      return ZkMasterKeyEnvelope.fromJson(decoded);
    } on ZkCryptoException {
      rethrow;
    } on FormatException {
      throw const ZkFormatException(
        'El envelope almacenado está corrupto o incompleto.',
      );
    }
  }

  @override
  Future<void> delete(String userId) =>
      secureStore.delete(storageKeyFor(userId));
}

/// Implementación en memoria para tests y arranque sin almacén seguro.
class InMemoryZkKeyStore implements ZkKeyStore {
  final Map<String, String> _values = <String, String>{};

  Map<String, String> get debugSnapshot => Map.unmodifiable(_values);

  @override
  Future<void> save(String userId, ZkMasterKeyEnvelope envelope) async {
    _values[SecureZkKeyStore.storageKeyFor(userId)] = envelope.toJsonString();
  }

  @override
  Future<ZkMasterKeyEnvelope?> load(String userId) async {
    final raw = _values[SecureZkKeyStore.storageKeyFor(userId)];
    if (raw == null) return null;
    return ZkMasterKeyEnvelope.fromJson(
      Map<String, dynamic>.from(jsonDecode(raw) as Map),
    );
  }

  @override
  Future<void> delete(String userId) async {
    _values.remove(SecureZkKeyStore.storageKeyFor(userId));
  }
}
