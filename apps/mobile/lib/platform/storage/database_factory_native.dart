import 'database_factory.dart';
import 'native_clinical_storage.dart';

/// Fábrica nativa de [PlatformStorage] respaldada por Drift + SQLCipher v4.
class NativeDatabaseFactory implements DatabaseFactory {
  const NativeDatabaseFactory();

  @override
  bool get supportsLocalEncryptedDb => true;

  @override
  String? get fallbackReason => null;

  @override
  PlatformStorage openClinicalStorage() => NativeClinicalStorage();
}
