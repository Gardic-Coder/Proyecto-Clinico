import 'storage/clinical_storage.dart';
import 'secure/secure_store.dart';

/// Punto único de selección de implementaciones dependientes de plataforma.
///
/// El bootstrap construye una instancia y la inyecta en `AppScope`; la UI y el
/// dominio solo ven estas interfaces. Así ningún widget ni servicio compartido
/// necesita consultar `kIsWeb` ni importar Drift, `dart:io` o plugins nativos.
class PlatformBackend {
  PlatformBackend({
    required this.name,
    required this.clinicalStorage,
    required this.secretStore,
    required this.secretKeyValueStore,
    required this.storageUsage,
    TempFileCleaner? tempFileCleaner,
    required this.isWeb,
  }) : tempFileCleaner = tempFileCleaner ?? NoopTempFileCleaner();

  /// Identificador legible (`native` o `web`) para telemetría sin PII.
  final String name;

  /// Almacenamiento clínico cifrado.
  final ClinicalStorage clinicalStorage;

  /// Almacén de secretos (DEK/MK) con clave no extraíble.
  final SecureStore secretStore;

  /// Almacén clave-valor de tokens de sesión.
  final SecretKeyValueStore secretKeyValueStore;

  /// Medición y limpieza del almacenamiento local.
  final StorageUsage storageUsage;

  /// Gestor de limpieza de archivos temporales y buffers efímeros (#32).
  final TempFileCleaner tempFileCleaner;

  /// `true` en Flutter Web. Solo el bootstrap y las fábricas lo consultan.
  final bool isWeb;
}
