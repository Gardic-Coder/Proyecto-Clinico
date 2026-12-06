import 'secure_store.dart';

/// Web: almacén efímero en memoria.
///
/// Evita guardar tokens o claves en `localStorage`/`IndexedDB` en claro. La
/// persistencia segura web (cookies HttpOnly + WebCrypto no extraíble) llega en
/// #250/#256; hasta entonces la sesión web no sobrevive a un refresco.
class WebSessionKeyValueStore implements SecretKeyValueStore {
  final Map<String, String> _values = <String, String>{};

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async {
    _values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _values.remove(key);
  }
}

SecretKeyValueStore createSecretKeyValueStore() => WebSessionKeyValueStore();

SecureStore createSecureStore({
  required SecretKeyValueStore keyValueStore,
}) =>
    InMemorySecureStore();
