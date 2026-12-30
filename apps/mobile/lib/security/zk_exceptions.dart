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

/// La frase de recuperación no cumple formato, diccionario o checksum (#252).
/// Mensaje intencionalmente genérico para no filtrar qué palabra falló.
class ZkRecoveryPhraseException extends ZkCryptoException {
  const ZkRecoveryPhraseException()
      : super('La frase de recuperación no es válida.');
}

/// Falló el proceso de recuperación de la MK sin filtrar detalles internos.
class ZkRecoveryFailedException extends ZkAuthenticationException {
  const ZkRecoveryFailedException()
      : super('No se pudo recuperar la clave maestra con la frase proporcionada.');
}

/// Se excedió el límite de intentos de recuperación en la ventana activa (#252).
class ZkRecoveryRateLimitedException extends ZkCryptoException {
  const ZkRecoveryRateLimitedException(this.retryAfter)
      : super(
          'Demasiados intentos de recuperación. Intenta nuevamente más tarde.',
        );

  final Duration retryAfter;
}
