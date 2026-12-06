import 'dart:math';

import '../platform/secure/keystore_secure_store.dart';
import 'storage_exceptions.dart';

/// Gestor de la Clave de Cifrado de Datos (DEK) de 256 bits en Keystore.
///
/// Reglas de seguridad (ADR 0005 §2.2 y §2.4.3):
/// - La DEK se genera localmente con CSPRNG (`Random.secure()`), 32 bytes (64 hex).
/// - Es independiente de la contraseña de la cuenta en servidor.
/// - Si ya existe un archivo de BD local y falta la DEK o está corrupta, nunca
///   regenera una clave nueva ni sobrescribe el Keystore silenciosamente.
class DekManager {
  DekManager({
    required this.secureStore,
    this.storageKey = defaultStorageKey,
    Random? random,
  }) : _random = random ?? Random.secure();

  static const String defaultStorageKey = 'mednexo.db.dek.v1';
  static const int dekByteLength = 32;
  static const int dekHexLength = dekByteLength * 2;
  static final RegExp _hex64Pattern = RegExp(r'^[0-9a-f]{64}$');

  final SecureKeyValueStore secureStore;
  final String storageKey;
  final Random _random;

  /// Valida que [candidate] sea una DEK hexadecimal de 256 bits exacta (64 chars).
  ///
  /// Impide valores malformados e inyección en `PRAGMA key = "x'...'";`.
  static bool isValidDekHex(String? candidate) {
    if (candidate == null || candidate.length != dekHexLength) return false;
    return _hex64Pattern.hasMatch(candidate);
  }

  /// Genera una DEK aleatoria de 256 bits en hexadecimal minúscula (64 chars).
  String generateDekHex() {
    final buffer = StringBuffer();
    for (var i = 0; i < dekByteLength; i++) {
      final byte = _random.nextInt(256);
      buffer.write(byte.toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  /// Obtiene la DEK existente o genera una nueva si no existe una BD previa.
  ///
  /// - Si la DEK existe y es válida, la devuelve.
  /// - Si la DEK existe pero es inválida, lanza [DatabaseDecryptionException]
  ///   sin modificar el Keystore.
  /// - Si no existe DEK y [databaseFileExists] es `true`, lanza
  ///   [DatabaseDecryptionException] para activar recuperación controlada.
  /// - Si no existe DEK y [databaseFileExists] es `false`, genera y persiste
  ///   una DEK nueva de 256 bits.
  Future<String> getOrCreateDek({required bool databaseFileExists}) async {
    final existing = await secureStore.read(storageKey);

    if (existing != null) {
      final normalized = existing.trim().toLowerCase();
      if (!isValidDekHex(normalized)) {
        throw const DatabaseDecryptionException(
          'La clave local almacenada en Keystore está corrupta o incompleta.',
          reason: DecryptionFailureReason.corruptedKey,
        );
      }
      return normalized;
    }

    if (databaseFileExists) {
      throw const DatabaseDecryptionException(
        'Existe una base de datos clínica local pero falta su clave en Android Keystore.',
        reason: DecryptionFailureReason.missingKeyForExistingDatabase,
      );
    }

    final freshDek = generateDekHex();
    await secureStore.write(storageKey, freshDek);
    return freshDek;
  }

  /// Lee la DEK actual sin crear una nueva (`null` si no existe).
  Future<String?> readExistingDek() async {
    final existing = await secureStore.read(storageKey);
    if (existing == null) return null;
    final normalized = existing.trim().toLowerCase();
    if (!isValidDekHex(normalized)) {
      throw const DatabaseDecryptionException(
        'La clave local almacenada en Keystore está corrupta o incompleta.',
        reason: DecryptionFailureReason.corruptedKey,
      );
    }
    return normalized;
  }

  /// Destruye la DEK en el Keystore (usado en crypto-shredding `#40` o reset confirmado).
  Future<void> destroyDek() => secureStore.delete(storageKey);
}
