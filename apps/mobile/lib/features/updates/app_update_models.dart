/// Versión instalada actualmente en el dispositivo Android.
class InstalledAppVersion {
  const InstalledAppVersion({
    required this.versionName,
    required this.buildNumber,
  });

  final String versionName;
  final int buildNumber;

  String get displayLabel => 'v$versionName ($buildNumber)';
}

/// Manifiesto remoto `latest.json` publicado en el repositorio público de
/// GitHub Releases para distribución OTA de APKs Android.
class AppReleaseManifest {
  const AppReleaseManifest({
    required this.versionName,
    required this.buildNumber,
    required this.apkUrl,
    required this.sha256,
    this.releaseNotes = '',
    this.publishedAt,
  });

  final String versionName;
  final int buildNumber;
  final String apkUrl;
  final String sha256;
  final String releaseNotes;
  final String? publishedAt;

  String get displayLabel => 'v$versionName ($buildNumber)';

  factory AppReleaseManifest.fromJson(Map<String, dynamic> json) {
    final versionName = (json['versionName'] as String?)?.trim() ?? '';
    final buildNumber = (json['buildNumber'] as num?)?.toInt() ?? 0;
    final apkUrl = (json['apkUrl'] as String?)?.trim() ?? '';
    final sha256 = (json['sha256'] as String?)?.trim().toLowerCase() ?? '';
    final releaseNotes = ((json['releaseNotes'] as String?) ?? '')
        .replaceAll(r'\n', '\n')
        .trim();
    final publishedAt = (json['publishedAt'] as String?)?.trim();

    if (versionName.isEmpty ||
        buildNumber <= 0 ||
        apkUrl.isEmpty ||
        sha256.length != 64) {
      throw const FormatException(
        'Manifiesto OTA incompleto o con SHA-256 inválido.',
      );
    }

    final parsedUri = Uri.tryParse(apkUrl);
    if (parsedUri == null || parsedUri.scheme != 'https') {
      throw const FormatException(
        'La URL de descarga del APK debe usar HTTPS.',
      );
    }

    return AppReleaseManifest(
      versionName: versionName,
      buildNumber: buildNumber,
      apkUrl: apkUrl,
      sha256: sha256,
      releaseNotes: releaseNotes,
      publishedAt: publishedAt,
    );
  }
}

/// Estado del flujo de comprobación, descarga e instalación OTA.
enum AppUpdateStatus {
  unsupported,
  idle,
  checking,
  upToDate,
  available,
  downloading,
  verifying,
  permissionRequired,
  installing,
  error,
}
