/// Fábrica del backend de plataforma que consume la aplicación.
library;

import 'ai/ai_backend_factory.dart';
import 'media/media_factory.dart';
import 'platform_backend.dart';
import 'platform_info.dart';
import 'secure/secure_store_factory.dart';
import 'storage/storage_factory.dart';

/// Construye el [PlatformBackend] de la plataforma en la que corre la app.
///
/// Es el único punto (junto al bootstrap) que conoce las fábricas concretas; el
/// resto del árbol recibe las interfaces ya resueltas.
PlatformBackend createPlatformBackend() {
  final keyValueStore = createSecretKeyValueStore();
  final databaseFactory = createDatabaseFactory();
  final storage = databaseFactory.openClinicalStorage();
  return PlatformBackend(
    name: isWebPlatform ? 'web' : 'native',
    clinicalStorage: storage,
    secretStore: createSecureStore(keyValueStore: keyValueStore),
    secretKeyValueStore: keyValueStore,
    storageUsage: createStorageUsage(storage),
    fileStore: createFileStore(),
    databaseFactory: databaseFactory,
    tempFileCleaner: createTempFileCleaner(),
    media: createPlatformMediaBundle(),
    capabilityRegistry: createCapabilityRegistry(),
    isWeb: isWebPlatform,
  );
}
