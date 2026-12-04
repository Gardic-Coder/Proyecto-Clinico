/// Excepciones tipadas de la capa de almacenamiento local cifrado (ADR 0005 / ADR 0009).
class StorageException implements Exception {
  const StorageException(this.message, {this.cause});

  final String message;
  final Object? cause;

  @override
  String toString() => cause == null
      ? 'StorageException: $message'
      : 'StorageException: $message (causa: $cause)';
}

/// Error al leer, escribir o eliminar secretos en el Keystore del sistema.
class SecureStorageException extends StorageException {
  const SecureStorageException(super.message, {super.cause});

  @override
  String toString() => cause == null
      ? 'SecureStorageException: $message'
      : 'SecureStorageException: $message (causa: $cause)';
}

/// Causa específica de un fallo de descifrado o validación de clave local.
enum DecryptionFailureReason {
  /// Existe un archivo de BD local en disco pero no existe la DEK en Keystore.
  missingKeyForExistingDatabase,

  /// La DEK recuperada del Keystore o recibida está corrupta o no tiene 256 bits hex.
  corruptedKey,

  /// La BD en disco no pudo descifrarse con la DEK provista (clave incorrecta o archivo dañado).
  invalidKeyOrCorruptedFile,

  /// El binario SQLite enlazado no activó SQLCipher v4 (`cipher=sqlcipher`, `legacy=4`).
  cipherNotSqlCipherV4,
}

/// Error crítico al abrir o descifrar la base de datos clínica local.
///
/// Conforme al ADR 0005 §2.4.3, esta excepción indica que nunca debe borrarse
/// ni recrearse silenciosamente la BD existente; debe escalarse a la pantalla
/// de recuperación controlada por el usuario.
class DatabaseDecryptionException extends StorageException {
  const DatabaseDecryptionException(
    super.message, {
    required this.reason,
    super.cause,
  });

  final DecryptionFailureReason reason;

  @override
  String toString() => cause == null
      ? 'DatabaseDecryptionException(${reason.name}): $message'
      : 'DatabaseDecryptionException(${reason.name}): $message (causa: $cause)';
}

/// Error al ejecutar una migración de esquema de la base de datos local.
class DatabaseMigrationException extends StorageException {
  const DatabaseMigrationException(
    super.message, {
    required this.fromVersion,
    required this.toVersion,
    super.cause,
  });

  final int fromVersion;
  final int toVersion;

  @override
  String toString() => cause == null
      ? 'DatabaseMigrationException(v$fromVersion -> v$toVersion): $message'
      : 'DatabaseMigrationException(v$fromVersion -> v$toVersion): $message (causa: $cause)';
}
