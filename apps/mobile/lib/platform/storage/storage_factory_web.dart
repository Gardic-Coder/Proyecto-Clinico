import 'clinical_storage.dart';
import 'database_factory.dart';
import 'database_factory_web.dart';
import 'file_store.dart';
import 'file_store_web.dart';
import 'web_clinical_storage.dart';

DatabaseFactory createDatabaseFactory() => const WebDatabaseFactory();

ClinicalStorage createClinicalStorage() =>
    createDatabaseFactory().openClinicalStorage();

StorageUsage createStorageUsage(ClinicalStorage storage) =>
    const WebStorageUsage();

FileStore createFileStore() => WebFileStore();

TempFileCleaner createTempFileCleaner() => WebTempFileCleaner();
