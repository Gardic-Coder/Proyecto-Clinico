import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../config.dart';
import 'app_update_models.dart';

/// Puente de plataforma para interactuar con el canal nativo Android
/// `mednexo/app_updater` (inyectable para tests unitarios).
abstract class AppUpdatePlatformBridge {
  bool get isSupported;
  Future<InstalledAppVersion> getInstalledVersion();
  Future<bool> canRequestPackageInstalls();
  Future<void> openUnknownSourcesSettings();
  Future<void> installApk(String filePath);
  Future<Directory> getUpdatesCacheDir();
}

/// Implementación nativa Android basada en `MethodChannel`.
class AndroidAppUpdateBridge implements AppUpdatePlatformBridge {
  AndroidAppUpdateBridge({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('mednexo/app_updater');

  final MethodChannel _channel;

  @override
  bool get isSupported => !kIsWeb && Platform.isAndroid;

  @override
  Future<InstalledAppVersion> getInstalledVersion() async {
    final raw = await _channel.invokeMapMethod<String, dynamic>(
      'getInstalledVersion',
    );
    return InstalledAppVersion(
      versionName: (raw?['versionName'] as String?) ?? '0.0.0',
      buildNumber: (raw?['buildNumber'] as num?)?.toInt() ?? 0,
    );
  }

  @override
  Future<bool> canRequestPackageInstalls() async {
    final allowed = await _channel.invokeMethod<bool>(
      'canRequestPackageInstalls',
    );
    return allowed ?? false;
  }

  @override
  Future<void> openUnknownSourcesSettings() async {
    await _channel.invokeMethod<void>('openUnknownSourcesSettings');
  }

  @override
  Future<void> installApk(String filePath) async {
    await _channel.invokeMethod<void>('installApk', {'filePath': filePath});
  }

  @override
  Future<Directory> getUpdatesCacheDir() async {
    final cache = await getTemporaryDirectory();
    final dir = Directory(p.join(cache.path, 'updates'));
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    return dir;
  }
}

/// Resultado de comprobar actualizaciones OTA.
class AppUpdateCheckResult {
  const AppUpdateCheckResult({
    required this.installed,
    required this.latest,
    required this.hasUpdate,
  });

  final InstalledAppVersion installed;
  final AppReleaseManifest? latest;
  final bool hasUpdate;
}

/// Servicio de actualizaciones OTA para Android respaldado por un repositorio
/// público de GitHub Releases (sin tokens ni secretos en el cliente).
class AppUpdateService {
  AppUpdateService({
    AppUpdatePlatformBridge? bridge,
    http.Client? httpClient,
    String? manifestUrl,
  })  : _bridge = bridge ?? AndroidAppUpdateBridge(),
        _http = httpClient ?? http.Client(),
        _ownsHttp = httpClient == null,
        _manifestUrl = manifestUrl ?? AppConfig.otaManifestUrl;

  final AppUpdatePlatformBridge _bridge;
  final http.Client _http;
  final bool _ownsHttp;
  final String _manifestUrl;

  bool get isSupported => _bridge.isSupported;

  Future<InstalledAppVersion?> getInstalledVersion() async {
    if (!isSupported) return null;
    return _bridge.getInstalledVersion();
  }

  Future<AppUpdateCheckResult> checkForUpdate({
    Duration timeout = const Duration(seconds: 10),
  }) async {
    if (!isSupported) {
      return const AppUpdateCheckResult(
        installed: InstalledAppVersion(versionName: '0.0.0', buildNumber: 0),
        latest: null,
        hasUpdate: false,
      );
    }

    final installed = await _bridge.getInstalledVersion();
    final uri = Uri.tryParse(_manifestUrl);
    if (uri == null || uri.scheme != 'https') {
      throw StateError('La URL del manifiesto OTA debe usar HTTPS.');
    }

    final response = await _http.get(
      uri,
      headers: const {'Accept': 'application/json'},
    ).timeout(timeout);

    if (response.statusCode == 404) {
      // Aún no hay releases publicados en el repositorio público.
      return AppUpdateCheckResult(
        installed: installed,
        latest: null,
        hasUpdate: false,
      );
    }
    if (response.statusCode != 200) {
      throw HttpException(
        'Error HTTP ${response.statusCode} al consultar actualizaciones.',
        uri: uri,
      );
    }

    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Formato de manifiesto OTA inválido.');
    }
    final manifest = AppReleaseManifest.fromJson(decoded);
    return AppUpdateCheckResult(
      installed: installed,
      latest: manifest,
      hasUpdate: manifest.buildNumber > installed.buildNumber,
    );
  }

  /// Descarga el APK a `cache/updates/`, verifica su SHA-256 y devuelve la ruta
  /// lista para instalar. Si el hash no coincide, elimina el archivo y lanza error.
  Future<String> downloadAndVerifyApk(
    AppReleaseManifest manifest, {
    void Function(int receivedBytes, int totalBytes)? onProgress,
    void Function()? onVerifying,
  }) async {
    final updatesDir = await _bridge.getUpdatesCacheDir();
    final safeVersion = manifest.versionName.replaceAll(
      RegExp(r'[^A-Za-z0-9._-]'),
      '_',
    );
    final fileName = 'mednexo-$safeVersion-${manifest.buildNumber}.apk';
    final targetFile = File(p.join(updatesDir.path, fileName));
    final partFile = File('${targetFile.path}.part');

    if (partFile.existsSync()) {
      await partFile.delete();
    }

    final request = http.Request('GET', Uri.parse(manifest.apkUrl));
    final streamed = await _http.send(request);
    if (streamed.statusCode != 200) {
      throw HttpException(
        'No se pudo descargar el APK (HTTP ${streamed.statusCode}).',
      );
    }

    final totalBytes = streamed.contentLength ?? 0;
    var receivedBytes = 0;
    final sink = partFile.openWrite();
    final hashSink = Sha256().newHashSink();

    try {
      await for (final chunk in streamed.stream) {
        sink.add(chunk);
        hashSink.add(chunk);
        receivedBytes += chunk.length;
        onProgress?.call(receivedBytes, totalBytes);
      }
      await sink.flush();
      await sink.close();
    } catch (_) {
      await sink.close();
      if (partFile.existsSync()) await partFile.delete();
      rethrow;
    }

    onVerifying?.call();
    hashSink.close();
    final digest = await hashSink.hash();
    final actualHex = digest.bytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();

    if (actualHex != manifest.sha256.toLowerCase()) {
      if (partFile.existsSync()) await partFile.delete();
      throw StateError(
        'Verificación SHA-256 fallida: el archivo descargado está corrupto o alterado.',
      );
    }

    if (targetFile.existsSync()) {
      await targetFile.delete();
    }
    await partFile.rename(targetFile.path);
    return targetFile.path;
  }

  Future<bool> canRequestPackageInstalls() => _bridge.canRequestPackageInstalls();

  Future<void> openUnknownSourcesSettings() =>
      _bridge.openUnknownSourcesSettings();

  Future<void> installApk(String filePath) => _bridge.installApk(filePath);

  void dispose() {
    if (_ownsHttp) {
      _http.close();
    }
  }
}
