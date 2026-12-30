import 'clinical_storage.dart';

/// Alias canónico de [ClinicalStorage] definido en la especificación de #266
/// (Parte 2 de #248) para referenciar el almacenamiento clínico por plataforma.
typedef PlatformStorage = ClinicalStorage;

/// Fábrica neutral de plataforma para crear instancias de [ClinicalStorage]
/// sin acoplar la UI compartida a Drift, `sqlite3` ni `dart:io` (#266).
abstract interface class DatabaseFactory {
  /// `true` en Android/iOS/desktop (SQLCipher v4 sobre Drift); `false` en PWA.
  bool get supportsLocalEncryptedDb;

  /// Explicación del modo degradado cuando no hay BD local (p. ej. PWA).
  String? get fallbackReason;

  /// Crea una nueva instancia de [PlatformStorage] lista para `initialize()`.
  PlatformStorage openClinicalStorage();
}
