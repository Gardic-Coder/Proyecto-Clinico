import 'database_factory.dart';
import 'web_clinical_storage.dart';

/// Fábrica web de [PlatformStorage] sin Drift, `sqlite3` ni `dart:io` (#266).
class WebDatabaseFactory implements DatabaseFactory {
  const WebDatabaseFactory();

  @override
  bool get supportsLocalEncryptedDb => false;

  @override
  String? get fallbackReason =>
      'Storage web pendiente de #250: la PWA no abre SQLite local y usa nube ZK.';

  @override
  PlatformStorage openClinicalStorage() => WebClinicalStorage();
}
