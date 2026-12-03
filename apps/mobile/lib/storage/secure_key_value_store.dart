import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'storage_exceptions.dart';

/// Contrato mínimo clave-valor respaldado por el almacén seguro del SO
/// (Android Keystore en producción, memoria controlada en tests).
abstract interface class SecureKeyValueStore {
  Future<String?> read(String key);

  Future<void> write(String key, String value);

  Future<void> delete(String key);
}

/// Implementación de producción sobre `flutter_secure_storage` v11+.
///
/// Usa el esquema nativo de Android Keystore (`RSA_ECB_OAEPwithSHA_256andMGF1Padding`
/// + `AES_GCM_NoPadding`, sin el deprecado `encryptedSharedPreferences`) con
/// `resetOnError: false` para impedir el borrado silencioso de la DEK ante un
/// fallo transitorio o anómalo del Keystore (ADR 0005 §2.4.3).
class FlutterSecureKeyValueStore implements SecureKeyValueStore {
  FlutterSecureKeyValueStore({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(
                resetOnError: false,
                migrateOnAlgorithmChange: true,
                migrateWithBackup: true,
                keyCipherAlgorithm:
                    KeyCipherAlgorithm.RSA_ECB_OAEPwithSHA_256andMGF1Padding,
                storageCipherAlgorithm:
                    StorageCipherAlgorithm.AES_GCM_NoPadding,
              ),
            );

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) async {
    try {
      return await _storage.read(key: key);
    } catch (e) {
      throw SecureStorageException(
        'No se pudo leer la clave "$key" desde el almacén seguro del dispositivo.',
        cause: e,
      );
    }
  }

  @override
  Future<void> write(String key, String value) async {
    try {
      await _storage.write(key: key, value: value);
    } catch (e) {
      throw SecureStorageException(
        'No se pudo guardar la clave "$key" en el almacén seguro del dispositivo.',
        cause: e,
      );
    }
  }

  @override
  Future<void> delete(String key) async {
    try {
      await _storage.delete(key: key);
    } catch (e) {
      throw SecureStorageException(
        'No se pudo eliminar la clave "$key" del almacén seguro del dispositivo.',
        cause: e,
      );
    }
  }
}

/// Implementación determinista en memoria para pruebas unitarias y de widgets.
class InMemorySecureKeyValueStore implements SecureKeyValueStore {
  InMemorySecureKeyValueStore({
    Map<String, String>? initialValues,
    this.failReadsWith,
    this.failWritesWith,
  }) : _values = Map<String, String>.from(initialValues ?? const {});

  final Map<String, String> _values;
  Object? failReadsWith;
  Object? failWritesWith;

  Map<String, String> get debugSnapshot => Map.unmodifiable(_values);

  @override
  Future<String?> read(String key) async {
    if (failReadsWith != null) {
      throw SecureStorageException(
        'Fallo simulado leyendo "$key".',
        cause: failReadsWith,
      );
    }
    return _values[key];
  }

  @override
  Future<void> write(String key, String value) async {
    if (failWritesWith != null) {
      throw SecureStorageException(
        'Fallo simulado escribiendo "$key".',
        cause: failWritesWith,
      );
    }
    _values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _values.remove(key);
  }
}
