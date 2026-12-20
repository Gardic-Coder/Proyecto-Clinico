import 'dart:typed_data';

/// Almacén clave-valor respaldado por el almacén seguro del sistema operativo
/// (Android Keystore, iOS Keychain, memoria controlada en tests).
///
/// Contrato neutral de plataforma: no importa `flutter_secure_storage`, por lo
/// que la UI y el dominio pueden depender de él sin arrastrar plugins nativos
/// al grafo web.
abstract interface class SecretKeyValueStore {
  Future<String?> read(String key);

  Future<void> write(String key, String value);

  Future<void> delete(String key);
}

/// Alias retrocompatible del contrato usado por el almacenamiento clínico y la
/// sesión antes de la abstracción de #248.
typedef SecureKeyValueStore = SecretKeyValueStore;

/// Cifrador de secretos custodiado por una clave no extraíble del SO
/// (Android Keystore / iOS Keychain).
///
/// Permite guardar la DEK y la MK como ciphertext: el material en claro nunca
/// se persiste en `SharedPreferences`, `localStorage` ni archivos.
abstract interface class SecureStore {
  Future<Uint8List?> readEncrypted(String key);

  Future<void> writeEncrypted(String key, Uint8List ciphertext);

  Future<void> delete(String key);
}

/// Cifrador de secretos en memoria para pruebas y como fallback controlado.
///
/// No aporta protección real: solo se usa en tests o cuando la plataforma no
/// ofrece un almacén seguro no extraíble. Nunca se usa en producción nativa.
class InMemorySecureStore implements SecureStore {
  InMemorySecureStore({Map<String, Uint8List>? initialValues})
      : _values = {
          for (final entry in (initialValues ?? const {}).entries)
            entry.key: Uint8List.fromList(entry.value),
        };

  final Map<String, Uint8List> _values;

  Map<String, Uint8List> get debugSnapshot => Map.unmodifiable(_values);

  @override
  Future<Uint8List?> readEncrypted(String key) async {
    final value = _values[key];
    return value == null ? null : Uint8List.fromList(value);
  }

  @override
  Future<void> writeEncrypted(String key, Uint8List ciphertext) async {
    _values[key] = Uint8List.fromList(ciphertext);
  }

  @override
  Future<void> delete(String key) async {
    _values.remove(key);
  }
}
