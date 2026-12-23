import 'ai/capability_registry.dart';
import 'media/platform_media.dart';
import 'secure/secure_store.dart';
import 'storage/clinical_storage.dart';
import 'storage/database_factory.dart';
import 'storage/file_store.dart';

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
    FileStore? fileStore,
    this.databaseFactory,
    TempFileCleaner? tempFileCleaner,
    this.media,
    this.capabilityRegistry,
    required this.isWeb,
  })  : fileStore = fileStore ?? InMemoryFileStore(),
        tempFileCleaner = tempFileCleaner ?? NoopTempFileCleaner();

  /// Identificador legible (`native` o `web`) para telemetría sin PII.
  final String name;

  /// Almacenamiento clínico cifrado.
  final PlatformStorage clinicalStorage;

  /// Almacén de secretos (DEK/MK) con clave no extraíble.
  final SecureStore secretStore;

  /// Almacén clave-valor de tokens de sesión.
  final SecretKeyValueStore secretKeyValueStore;

  /// Medición y limpieza del almacenamiento local.
  final StorageUsage storageUsage;

  /// Almacén binario por plataforma sin exponer `dart:io` (#266).
  final FileStore fileStore;

  /// Fábrica de BD cifrada por plataforma (#266).
  final DatabaseFactory? databaseFactory;

  /// Gestor de limpieza de archivos temporales y buffers efímeros (#32).
  final TempFileCleaner tempFileCleaner;

  /// Adaptadores de grabación, archivos, cámara, compartir y notificaciones (#267).
  final PlatformMediaBundle? media;

  /// Registro de capacidades y backends de IA resuelto por plataforma (#268).
  final CapabilityRegistry? capabilityRegistry;

  /// `true` en Flutter Web. Solo el bootstrap y las fábricas lo consultan.
  final bool isWeb;
}
