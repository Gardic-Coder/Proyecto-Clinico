import '../../storage/temp_file_cleaner.dart';
import 'clinical_storage.dart';
import 'database_factory.dart';
import 'database_factory_native.dart';
import 'file_store.dart';
import 'file_store_native.dart';
import 'native_clinical_storage.dart';

DatabaseFactory createDatabaseFactory() => const NativeDatabaseFactory();

ClinicalStorage createClinicalStorage() =>
    createDatabaseFactory().openClinicalStorage();

StorageUsage createStorageUsage(ClinicalStorage storage) =>
    NativeStorageUsage(storage);

FileStore createFileStore() => NativeFileStore();

TempFileCleaner createTempFileCleaner() => NativeTempFileCleaner();
