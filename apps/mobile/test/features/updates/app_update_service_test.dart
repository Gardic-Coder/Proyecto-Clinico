import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mednexo/features/updates/app_update_controller.dart';
import 'package:mednexo/features/updates/app_update_models.dart';
import 'package:mednexo/features/updates/app_update_service.dart';

class _FakeBridge implements AppUpdatePlatformBridge {
  _FakeBridge({
    required this.installed,
    required this.cacheDir,
    this.canInstall = true,
  });

  final InstalledAppVersion installed;
  final Directory cacheDir;
  bool canInstall;
  String? lastInstalledPath;
  bool openedSettings = false;

  @override
  bool get isSupported => true;

  @override
  Future<InstalledAppVersion> getInstalledVersion() async => installed;

  @override
  Future<bool> canRequestPackageInstalls() async => canInstall;

  @override
  Future<void> openUnknownSourcesSettings() async {
    openedSettings = true;
  }

  @override
  Future<void> installApk(String filePath) async {
    lastInstalledPath = filePath;
  }

  @override
  Future<Directory> getUpdatesCacheDir() async => cacheDir;
}

Future<String> _sha256Hex(List<int> bytes) async {
  final digest = await Sha256().hash(bytes);
  return digest.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('mednexo_ota_test_');
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('AppReleaseManifest rechaza URL HTTP y SHA-256 incompleto', () {
    expect(
      () => AppReleaseManifest.fromJson({
        'versionName': '0.2.1',
        'buildNumber': 4,
        'apkUrl': 'http://insecure.example/app.apk',
        'sha256': 'a' * 64,
      }),
      throwsFormatException,
    );

    expect(
      () => AppReleaseManifest.fromJson({
        'versionName': '0.2.1',
        'buildNumber': 4,
        'apkUrl': 'https://github.com/Gardic-Coder/mednexo-releases/releases/download/v0.2.1/app.apk',
        'sha256': 'abc123',
      }),
      throwsFormatException,
    );
  });

  test('checkForUpdate detecta nueva versión cuando buildNumber es mayor', () async {
    final apkBytes = utf8.encode('fake-apk-binary-payload-v0.2.1');
    final hash = await _sha256Hex(apkBytes);
    final bridge = _FakeBridge(
      installed: const InstalledAppVersion(versionName: '0.2.0', buildNumber: 3),
      cacheDir: tempDir,
    );
    final client = MockClient((req) async {
      return http.Response(
        jsonEncode({
          'versionName': '0.2.1',
          'buildNumber': 4,
          'apkUrl':
              'https://github.com/Gardic-Coder/mednexo-releases/releases/download/v0.2.1/mednexo.apk',
          'sha256': hash,
          'releaseNotes': 'Mejoras de UI',
        }),
        200,
      );
    });

    final service = AppUpdateService(
      bridge: bridge,
      httpClient: client,
      manifestUrl:
          'https://github.com/Gardic-Coder/mednexo-releases/releases/latest/download/latest.json',
    );
    final result = await service.checkForUpdate();

    expect(result.hasUpdate, isTrue);
    expect(result.latest?.versionName, '0.2.1');
    expect(result.latest?.buildNumber, 4);
  });

  test('checkForUpdate retorna sin actualización ante 404 (sin releases aún)', () async {
    final bridge = _FakeBridge(
      installed: const InstalledAppVersion(versionName: '0.2.0', buildNumber: 3),
      cacheDir: tempDir,
    );
    final client = MockClient((_) async => http.Response('Not Found', 404));
    final service = AppUpdateService(
      bridge: bridge,
      httpClient: client,
      manifestUrl:
          'https://github.com/Gardic-Coder/mednexo-releases/releases/latest/download/latest.json',
    );

    final result = await service.checkForUpdate();
    expect(result.hasUpdate, isFalse);
    expect(result.latest, isNull);
  });

  test('checkForUpdate decodifica UTF-8 correctamente aunque GitHub envíe application/octet-stream', () async {
    final apkBytes = utf8.encode('fake-apk-utf8-test');
    final hash = await _sha256Hex(apkBytes);
    final bridge = _FakeBridge(
      installed: const InstalledAppVersion(versionName: '0.2.1', buildNumber: 2004),
      cacheDir: tempDir,
    );
    final rawUtf8Bytes = utf8.encode(
      jsonEncode({
        'versionName': '0.2.2',
        'buildNumber': 2005,
        'apkUrl':
            'https://github.com/Gardic-Coder/mednexo-releases/releases/download/v0.2.2/mednexo.apk',
        'sha256': hash,
        'releaseNotes': '• Botón oficial de sesión\\n• Opción A y telemetría',
      }),
    );
    final client = MockClient((_) async {
      return http.Response.bytes(
        rawUtf8Bytes,
        200,
        headers: {'content-type': 'application/octet-stream'},
      );
    });
    final service = AppUpdateService(
      bridge: bridge,
      httpClient: client,
      manifestUrl:
          'https://github.com/Gardic-Coder/mednexo-releases/releases/latest/download/latest.json',
    );

    final result = await service.checkForUpdate();
    expect(result.hasUpdate, isTrue);
    expect(
      result.latest?.releaseNotes,
      '• Botón oficial de sesión\n• Opción A y telemetría',
    );
  });

  test('downloadAndVerifyApk valida SHA-256 y rechaza archivos alterados', () async {
    final apkBytes = utf8.encode('signed-mednexo-apk-content');
    final validHash = await _sha256Hex(apkBytes);
    final bridge = _FakeBridge(
      installed: const InstalledAppVersion(versionName: '0.2.0', buildNumber: 3),
      cacheDir: tempDir,
    );

    final okClient = MockClient.streaming((req, _) async {
      return http.StreamedResponse(
        Stream.value(apkBytes),
        200,
        contentLength: apkBytes.length,
      );
    });
    final okService = AppUpdateService(
      bridge: bridge,
      httpClient: okClient,
      manifestUrl:
          'https://github.com/Gardic-Coder/mednexo-releases/releases/latest/download/latest.json',
    );

    final manifest = AppReleaseManifest(
      versionName: '0.2.1',
      buildNumber: 4,
      apkUrl:
          'https://github.com/Gardic-Coder/mednexo-releases/releases/download/v0.2.1/mednexo.apk',
      sha256: validHash,
    );
    final downloadedPath = await okService.downloadAndVerifyApk(manifest);
    expect(File(downloadedPath).existsSync(), isTrue);

    final badManifest = AppReleaseManifest(
      versionName: '0.2.1',
      buildNumber: 4,
      apkUrl: manifest.apkUrl,
      sha256: '0' * 64,
    );
    await expectLater(
      () => okService.downloadAndVerifyApk(badManifest),
      throwsStateError,
    );
  });

  test('AppUpdateController solicita permiso si Android bloquea fuentes desconocidas', () async {
    final apkBytes = utf8.encode('signed-mednexo-apk-content');
    final validHash = await _sha256Hex(apkBytes);
    final bridge = _FakeBridge(
      installed: const InstalledAppVersion(versionName: '0.2.0', buildNumber: 3),
      cacheDir: tempDir,
      canInstall: false,
    );
    final client = MockClient.streaming((req, _) async {
      if (req.url.path.endsWith('latest.json')) {
        final body = utf8.encode(
          jsonEncode({
            'versionName': '0.2.1',
            'buildNumber': 4,
            'apkUrl':
                'https://github.com/Gardic-Coder/mednexo-releases/releases/download/v0.2.1/mednexo.apk',
            'sha256': validHash,
          }),
        );
        return http.StreamedResponse(Stream.value(body), 200);
      }
      return http.StreamedResponse(
        Stream.value(apkBytes),
        200,
        contentLength: apkBytes.length,
      );
    });

    final controller = AppUpdateController(
      service: AppUpdateService(
        bridge: bridge,
        httpClient: client,
        manifestUrl:
            'https://github.com/Gardic-Coder/mednexo-releases/releases/latest/download/latest.json',
      ),
    );
    addTearDown(controller.dispose);

    await controller.checkForUpdate();
    expect(controller.status, AppUpdateStatus.available);

    await controller.downloadAndInstall();
    expect(controller.status, AppUpdateStatus.permissionRequired);
    expect(bridge.lastInstalledPath, isNull);

    bridge.canInstall = true;
    await controller.retryInstallAfterPermission();
    expect(bridge.lastInstalledPath, isNotNull);
  });
}
