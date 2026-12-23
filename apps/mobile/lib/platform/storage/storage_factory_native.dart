import '../../storage/temp_file_cleaner.dart';
import 'clinical_storage.dart';
import 'native_clinical_storage.dart';

ClinicalStorage createClinicalStorage() => NativeClinicalStorage();

StorageUsage createStorageUsage(ClinicalStorage storage) =>
    NativeStorageUsage(storage);

TempFileCleaner createTempFileCleaner() => NativeTempFileCleaner();
