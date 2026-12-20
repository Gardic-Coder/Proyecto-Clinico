import 'dart:math';
import 'dart:typed_data';

/// Fuente de bytes aleatorios criptográficamente segura.
///
/// Se inyecta en el resto de la capa ZK para poder usar vectores deterministas
/// en tests sin relajar la implementación de producción.
abstract interface class ZkSecureRandom {
  Uint8List nextBytes(int length);
}

/// Implementación de producción basada en `Random.secure()`.
///
/// `Random.secure()` usa el CSPRNG del sistema (Android Keystore/OpenSSL,
/// SecRandomCopyBytes en iOS y `crypto.getRandomValues` en web).
class SystemZkSecureRandom implements ZkSecureRandom {
  SystemZkSecureRandom({Random? random}) : _random = random ?? Random.secure();

  final Random _random;

  @override
  Uint8List nextBytes(int length) {
    if (length < 0) {
      throw ArgumentError.value(length, 'length', 'Debe ser >= 0.');
    }
    final bytes = Uint8List(length);
    for (var i = 0; i < length; i++) {
      bytes[i] = _random.nextInt(256);
    }
    return bytes;
  }
}
