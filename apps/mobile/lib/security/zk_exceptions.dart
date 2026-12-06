/// Errores de la capa de cifrado Zero-Knowledge (ADR 0018, issue #251).
///
/// Ninguno de estos errores incluye claves, contraseñas, texto clínico ni el
/// contenido del blob. Los mensajes son aptos para logs PII-free.
sealed class ZkCryptoException implements Exception {
  const ZkCryptoException(this.message);

  final String message;

  @override
  String toString() => '$runtimeType: $message';
}

/// El envelope o blob tiene un formato inválido, campos ausentes o longitudes
/// incorrectas.
class ZkFormatException extends ZkCryptoException {
  const ZkFormatException(super.message);
}

/// La autenticación AES-GCM falló: contraseña incorrecta, AAD manipulada,
/// blob intercambiado, ciphertext/tag alterados o clave equivocada.
class ZkAuthenticationException extends ZkCryptoException {
  const ZkAuthenticationException(super.message);
}

/// La contraseña no permite desenvolver la MK.
class ZkWrongPasswordException extends ZkAuthenticationException {
  const ZkWrongPasswordException()
      : super('La contraseña no permite desbloquear la clave maestra.');
}

/// No hay una MK para la `key_version` solicitada.
class ZkKeyVersionUnavailableException extends ZkCryptoException {
  const ZkKeyVersionUnavailableException(int keyVersion)
      : super('No hay una clave maestra disponible para key_version=$keyVersion.');
}

/// Se detectó reutilización de IV para la misma clave de entidad.
class ZkNonceReuseException extends ZkCryptoException {
  const ZkNonceReuseException()
      : super('Reutilización de IV detectada para la misma clave de entidad.');
}

/// Faltan metadatos obligatorios en la entidad o su versión es inválida.
class ZkInvalidEntityException extends ZkCryptoException {
  const ZkInvalidEntityException(super.message);
}
