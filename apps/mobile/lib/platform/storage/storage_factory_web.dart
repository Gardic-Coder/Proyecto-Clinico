import 'clinical_storage.dart';
import 'web_clinical_storage.dart';

ClinicalStorage createClinicalStorage() => WebClinicalStorage();

StorageUsage createStorageUsage(ClinicalStorage storage) =>
    const WebStorageUsage();

TempFileCleaner createTempFileCleaner() => WebTempFileCleaner();
