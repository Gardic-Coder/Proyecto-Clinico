import 'clinical_storage.dart';

import 'storage_factory_native.dart'
    if (dart.library.js_interop) 'storage_factory_web.dart' as impl;

/// Crea el almacenamiento clínico de la plataforma actual.
ClinicalStorage createClinicalStorage() => impl.createClinicalStorage();

/// Crea el servicio de medición de almacenamiento para [storage].
StorageUsage createStorageUsage(ClinicalStorage storage) =>
    impl.createStorageUsage(storage);

/// Crea el gestor de limpieza de archivos temporales de la plataforma actual.
TempFileCleaner createTempFileCleaner() => impl.createTempFileCleaner();
