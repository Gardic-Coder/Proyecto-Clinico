import 'package:flutter/foundation.dart';

import 'app_update_models.dart';
import 'app_update_service.dart';

/// Controlador reactivo del ciclo de actualización OTA Android para `Ajustes`
/// y comprobación silenciosa al arrancar.
class AppUpdateController extends ChangeNotifier {
  AppUpdateController({AppUpdateService? service})
      : _service = service ?? AppUpdateService(),
        _ownsService = service == null {
    _status = _service.isSupported
        ? AppUpdateStatus.idle
        : AppUpdateStatus.unsupported;
  }

  final AppUpdateService _service;
  final bool _ownsService;

  late AppUpdateStatus _status;
  InstalledAppVersion? _installed;
  AppReleaseManifest? _availableRelease;
  String? _downloadedApkPath;
  int _receivedBytes = 0;
  int _totalBytes = 0;
  String? _error;
  bool _disposed = false;

  AppUpdateStatus get status => _status;
  bool get isSupported => _service.isSupported;
  InstalledAppVersion? get installed => _installed;
  AppReleaseManifest? get availableRelease => _availableRelease;
  bool get hasUpdate => _availableRelease != null &&
      (_status == AppUpdateStatus.available ||
          _status == AppUpdateStatus.downloading ||
          _status == AppUpdateStatus.verifying ||
          _status == AppUpdateStatus.permissionRequired ||
          _status == AppUpdateStatus.installing);
  bool get isBusy =>
      _status == AppUpdateStatus.checking ||
      _status == AppUpdateStatus.downloading ||
      _status == AppUpdateStatus.verifying;
  double get progress =>
      _totalBytes > 0 ? (_receivedBytes / _totalBytes).clamp(0.0, 1.0) : 0.0;
  String? get error => _error;

  Future<void> loadInstalledVersion() async {
    if (!isSupported) return;
    try {
      _installed = await _service.getInstalledVersion();
      _notify();
    } catch (_) {
      // Silencioso en entornos sin canal nativo.
    }
  }

  Future<void> checkForUpdate({bool silent = false}) async {
    if (!isSupported || isBusy) return;
    _status = AppUpdateStatus.checking;
    _error = null;
    _notify();

    try {
      final result = await _service.checkForUpdate();
      _installed = result.installed;
      if (result.hasUpdate && result.latest != null) {
        _availableRelease = result.latest;
        _status = AppUpdateStatus.available;
      } else {
        _availableRelease = null;
        _status = AppUpdateStatus.upToDate;
      }
    } catch (e) {
      if (silent) {
        _status = AppUpdateStatus.idle;
      } else {
        _status = AppUpdateStatus.error;
        _error = 'No se pudo comprobar actualizaciones: $e';
      }
    }
    _notify();
  }

  Future<void> downloadAndInstall() async {
    final release = _availableRelease;
    if (!isSupported || release == null || isBusy) return;

    _error = null;
    _receivedBytes = 0;
    _totalBytes = 0;
    _status = AppUpdateStatus.downloading;
    _notify();

    try {
      final apkPath = await _service.downloadAndVerifyApk(
        release,
        onProgress: (received, total) {
          _receivedBytes = received;
          _totalBytes = total;
          _notify();
        },
        onVerifying: () {
          _status = AppUpdateStatus.verifying;
          _notify();
        },
      );
      _downloadedApkPath = apkPath;

      final canInstall = await _service.canRequestPackageInstalls();
      if (!canInstall) {
        _status = AppUpdateStatus.permissionRequired;
        _notify();
        return;
      }

      _status = AppUpdateStatus.installing;
      _notify();
      await _service.installApk(apkPath);
      _status = AppUpdateStatus.available;
      _notify();
    } catch (e) {
      _status = AppUpdateStatus.error;
      _error = 'Error al actualizar: $e';
      _notify();
    }
  }

  Future<void> openInstallPermissionSettings() async {
    if (!isSupported) return;
    await _service.openUnknownSourcesSettings();
  }

  Future<void> retryInstallAfterPermission() async {
    final path = _downloadedApkPath;
    if (!isSupported || path == null) return;
    final canInstall = await _service.canRequestPackageInstalls();
    if (!canInstall) {
      await _service.openUnknownSourcesSettings();
      return;
    }
    _status = AppUpdateStatus.installing;
    _notify();
    try {
      await _service.installApk(path);
      _status = AppUpdateStatus.available;
    } catch (e) {
      _status = AppUpdateStatus.error;
      _error = 'No se pudo abrir el instalador: $e';
    }
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    if (_ownsService) _service.dispose();
    super.dispose();
  }
}
