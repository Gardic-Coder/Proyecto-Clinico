import 'dart:async';
import 'dart:ui' show AppLifecycleState;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../platform/platform_info.dart';

/// Resultado de la evaluación de integridad y capacidades de seguridad del
/// dispositivo (SEC-17 / #138).
class DeviceIntegrityStatus {
  const DeviceIntegrityStatus({
    required this.platform,
    required this.compromised,
    required this.reasons,
    required this.supportsFlagSecure,
    required this.supportsDeviceCredential,
  });

  final String platform;
  final bool compromised;
  final List<String> reasons;
  final bool supportsFlagSecure;
  final bool supportsDeviceCredential;

  /// En PWA/Web no existe `FLAG_SECURE` ni garantía de persistencia local.
  static const DeviceIntegrityStatus webDefault = DeviceIntegrityStatus(
    platform: 'web',
    compromised: false,
    reasons: <String>[],
    supportsFlagSecure: false,
    supportsDeviceCredential: false,
  );

  static const DeviceIntegrityStatus unknownNative = DeviceIntegrityStatus(
    platform: 'native',
    compromised: false,
    reasons: <String>[],
    supportsFlagSecure: true,
    supportsDeviceCredential: false,
  );

  /// Política de degradación segura cuando se detecta root/tamper.
  bool get shouldDegradeSafely => compromised;
}

/// Puente hacia las capacidades de seguridad del sistema operativo.
abstract interface class DeviceSecurityBridge {
  Future<bool> setFlagSecure(bool enabled);

  Future<DeviceIntegrityStatus> checkIntegrity();
}

/// Implementación nativa respaldada por `MethodChannel('mednexo/device_security')`.
class MethodChannelDeviceSecurityBridge implements DeviceSecurityBridge {
  const MethodChannelDeviceSecurityBridge({
    MethodChannel? channel,
  }) : _channel = channel ?? defaultChannel;

  static const MethodChannel defaultChannel =
      MethodChannel('mednexo/device_security');

  final MethodChannel _channel;

  @override
  Future<bool> setFlagSecure(bool enabled) async {
    if (isWebPlatform) return false;
    try {
      final result = await _channel.invokeMethod<bool>(
        'setFlagSecure',
        <String, Object>{'enabled': enabled},
      );
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<DeviceIntegrityStatus> checkIntegrity() async {
    if (isWebPlatform) return DeviceIntegrityStatus.webDefault;
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'checkIntegrity',
      );
      if (raw == null) return DeviceIntegrityStatus.unknownNative;
      final rawReasons = raw['reasons'];
      final reasons = rawReasons is List
          ? rawReasons.map((e) => '$e').toList(growable: false)
          : const <String>[];
      return DeviceIntegrityStatus(
        platform: (raw['platform'] as String?) ?? 'native',
        compromised: raw['compromised'] == true,
        reasons: reasons,
        supportsFlagSecure: raw['supportsFlagSecure'] == true,
        supportsDeviceCredential: raw['supportsDeviceCredential'] == true,
      );
    } catch (_) {
      return DeviceIntegrityStatus.unknownNative;
    }
  }
}

/// Implementación web que documenta explícitamente las limitaciones de PWA.
class WebDeviceSecurityBridge implements DeviceSecurityBridge {
  const WebDeviceSecurityBridge();

  @override
  Future<bool> setFlagSecure(bool enabled) async => false;

  @override
  Future<DeviceIntegrityStatus> checkIntegrity() async =>
      DeviceIntegrityStatus.webDefault;
}

/// Controlador de endurecimiento del dispositivo (SEC-17 / #138):
/// - Aplica `FLAG_SECURE` con conteo de referencias en pantallas clínicas.
/// - Gestiona bloqueo por inactividad y cortina de privacidad en segundo plano.
/// - Evalúa root/tamper y aplica degradación segura (fuerza protección de
///   pantalla y muestra aviso accionable).
class DeviceHardeningController extends ChangeNotifier {
  DeviceHardeningController({
    DeviceSecurityBridge? bridge,
    DateTime Function()? clock,
    bool initialScreenProtection = true,
    bool initialInactivityLockEnabled = false,
    Duration initialInactivityTimeout = const Duration(minutes: 5),
    bool initialPrivacyCurtainEnabled = true,
  })  : _bridge = bridge ??
            (isWebPlatform
                ? const WebDeviceSecurityBridge()
                : const MethodChannelDeviceSecurityBridge()),
        _clock = clock ?? DateTime.now,
        _screenProtectionEnabled = initialScreenProtection,
        _inactivityLockEnabled = initialInactivityLockEnabled,
        _inactivityTimeout = initialInactivityTimeout,
        _privacyCurtainEnabled = initialPrivacyCurtainEnabled {
    _lastActivityAt = _clock();
  }

  static const String _kScreenProtection = 'mednexo.sec17.screen_protection';
  static const String _kInactivityLock = 'mednexo.sec17.inactivity_lock';
  static const String _kInactivityMinutes = 'mednexo.sec17.inactivity_minutes';
  static const String _kPrivacyCurtain = 'mednexo.sec17.privacy_curtain';

  static const List<Duration> allowedTimeouts = <Duration>[
    Duration(minutes: 1),
    Duration(minutes: 5),
    Duration(minutes: 15),
    Duration(minutes: 30),
  ];

  final DeviceSecurityBridge _bridge;
  final DateTime Function() _clock;

  bool _screenProtectionEnabled;
  bool _inactivityLockEnabled;
  Duration _inactivityTimeout;
  bool _privacyCurtainEnabled;
  bool _isLocked = false;
  bool _isPrivacyCurtainVisible = false;
  bool _flagSecureActive = false;
  int _protectedScreenDepth = 0;
  DateTime _lastActivityAt = DateTime.now();
  DateTime? _pausedAt;
  DeviceIntegrityStatus _integrity = isWebPlatform
      ? DeviceIntegrityStatus.webDefault
      : DeviceIntegrityStatus.unknownNative;
  bool _disposed = false;

  bool get screenProtectionEnabled => _screenProtectionEnabled;
  bool get inactivityLockEnabled => _inactivityLockEnabled;
  Duration get inactivityTimeout => _inactivityTimeout;
  bool get privacyCurtainEnabled => _privacyCurtainEnabled;
  bool get isLocked => _isLocked;
  bool get isPrivacyCurtainVisible => _isPrivacyCurtainVisible;
  bool get isFlagSecureActive => _flagSecureActive;
  int get protectedScreenDepth => _protectedScreenDepth;
  DeviceIntegrityStatus get integrity => _integrity;
  bool get isDeviceCompromised => _integrity.compromised;

  /// Carga preferencias persistidas y evalúa integridad del dispositivo.
  Future<void> initialize() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _screenProtectionEnabled = prefs.getBool(_kScreenProtection) ?? true;
      _inactivityLockEnabled = prefs.getBool(_kInactivityLock) ?? false;
      final minutes = prefs.getInt(_kInactivityMinutes) ?? 5;
      _inactivityTimeout = Duration(minutes: minutes.clamp(1, 60));
      _privacyCurtainEnabled = prefs.getBool(_kPrivacyCurtain) ?? true;
    } catch (_) {}

    await evaluateDeviceIntegrity();
    await _syncFlagSecure();
    _notify();
  }

  /// Evalúa señales de root/tamper y aplica degradación segura si corresponde.
  Future<DeviceIntegrityStatus> evaluateDeviceIntegrity() async {
    _integrity = await _bridge.checkIntegrity();
    if (_integrity.shouldDegradeSafely) {
      // Degradación segura: fuerza protección contra capturas y cortina.
      _screenProtectionEnabled = true;
      _privacyCurtainEnabled = true;
      await _syncFlagSecure();
    }
    _notify();
    return _integrity;
  }

  Future<void> setScreenProtectionEnabled(bool enabled) async {
    if (_integrity.shouldDegradeSafely && !enabled) {
      // No permite desactivar FLAG_SECURE en dispositivos comprometidos.
      return;
    }
    if (_screenProtectionEnabled == enabled) return;
    _screenProtectionEnabled = enabled;
    await _syncFlagSecure();
    _notify();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kScreenProtection, enabled);
    } catch (_) {}
  }

  Future<void> setInactivityLockEnabled(bool enabled) async {
    if (_inactivityLockEnabled == enabled) return;
    _inactivityLockEnabled = enabled;
    if (!enabled) {
      _isLocked = false;
    } else {
      _lastActivityAt = _clock();
    }
    _notify();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kInactivityLock, enabled);
    } catch (_) {}
  }

  Future<void> setInactivityTimeout(Duration timeout) async {
    final clamped = Duration(minutes: timeout.inMinutes.clamp(1, 60));
    if (_inactivityTimeout == clamped) return;
    _inactivityTimeout = clamped;
    _notify();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_kInactivityMinutes, clamped.inMinutes);
    } catch (_) {}
  }

  Future<void> setPrivacyCurtainEnabled(bool enabled) async {
    if (_integrity.shouldDegradeSafely && !enabled) return;
    if (_privacyCurtainEnabled == enabled) return;
    _privacyCurtainEnabled = enabled;
    if (!enabled) _isPrivacyCurtainVisible = false;
    _notify();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kPrivacyCurtain, enabled);
    } catch (_) {}
  }

  /// Llamado al montar una pantalla con PHI (notas clínicas, editor, libreta).
  Future<void> acquireScreenProtection() async {
    _protectedScreenDepth++;
    await _syncFlagSecure();
    _notify();
  }

  /// Llamado al desmontar una pantalla con PHI.
  Future<void> releaseScreenProtection() async {
    if (_protectedScreenDepth > 0) {
      _protectedScreenDepth--;
    }
    await _syncFlagSecure();
    _notify();
  }

  /// Registra interacción activa del usuario para reiniciar el temporizador.
  void recordUserActivity() {
    if (_isLocked) return;
    _lastActivityAt = _clock();
  }

  /// Comprueba si ha expirado el tiempo de inactividad configurado.
  bool checkInactivity() {
    if (!_inactivityLockEnabled || _isLocked) return _isLocked;
    final elapsed = _clock().difference(_lastActivityAt);
    if (elapsed >= _inactivityTimeout) {
      _isLocked = true;
      _notify();
      return true;
    }
    return false;
  }

  /// Responde a cambios de ciclo de vida (cortina de privacidad y bloqueo).
  void handleLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        _pausedAt ??= _clock();
        if (_privacyCurtainEnabled && !_isPrivacyCurtainVisible) {
          _isPrivacyCurtainVisible = true;
          _notify();
        }
      case AppLifecycleState.resumed:
        final pausedAt = _pausedAt;
        _pausedAt = null;
        _isPrivacyCurtainVisible = false;
        if (_inactivityLockEnabled && pausedAt != null) {
          final away = _clock().difference(pausedAt);
          if (away >= _inactivityTimeout) {
            _isLocked = true;
          }
        }
        _notify();
      case AppLifecycleState.detached:
        break;
    }
  }

  void lockNow() {
    if (_isLocked) return;
    _isLocked = true;
    _notify();
  }

  void unlock() {
    if (!_isLocked) return;
    _isLocked = false;
    _lastActivityAt = _clock();
    _notify();
  }

  Future<void> _syncFlagSecure() async {
    final shouldProtect =
        _screenProtectionEnabled && (_protectedScreenDepth > 0 || _integrity.shouldDegradeSafely);
    if (shouldProtect == _flagSecureActive) return;
    final applied = await _bridge.setFlagSecure(shouldProtect);
    _flagSecureActive = shouldProtect && applied;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
