import 'secure_store.dart';

import 'secure_store_factory_native.dart'
    if (dart.library.js_interop) 'secure_store_factory_web.dart' as impl;

/// Selecciona el almacén seguro adecuado en tiempo de compilación.
SecretKeyValueStore createSecretKeyValueStore() =>
    impl.createSecretKeyValueStore();

/// Crea el cifrador de secretos (DEK/MK) para la plataforma actual.
SecureStore createSecureStore({
  required SecretKeyValueStore keyValueStore,
}) =>
    impl.createSecureStore(keyValueStore: keyValueStore);
