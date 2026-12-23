import 'clinical_storage.dart';
import 'database_factory.dart';
import 'file_store.dart';

import 'storage_factory_native.dart'
    if (dart.library.js_interop) 'storage_factory_web.dart' as impl;

/// Crea la fábrica de base de datos de la plataforma actual (#266).
DatabaseFactory createDatabaseFactory() => impl.createDatabaseFactory();

/// Crea el almacenamiento clínico de la plataforma actual.
ClinicalStorage createClinicalStorage() => impl.createClinicalStorage();

/// Crea el servicio de medición de almacenamiento para [storage].
StorageUsage createStorageUsage(ClinicalStorage storage) =>
    impl.createStorageUsage(storage);

/// Crea el almacén de archivos binarios de la plataforma actual (#266).
FileStore createFileStore() => impl.createFileStore();

/// Crea el gestor de limpieza de archivos temporales de la plataforma actual.
TempFileCleaner createTempFileCleaner() => impl.createTempFileCleaner();
