import 'keystore_secure_store.dart';

/// Android/iOS: Keystore y Keychain a través de `flutter_secure_storage`.
SecretKeyValueStore createSecretKeyValueStore() =>
    FlutterSecureKeyValueStore();

SecureStore createSecureStore({
  required SecretKeyValueStore keyValueStore,
}) =>
    KeystoreSecretStore(keyValueStore);
