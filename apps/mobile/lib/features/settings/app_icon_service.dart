import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/state/session.dart';
import '../../privacy/privacy_settings.dart';
import '../../storage/uuid_v7.dart';
import '../updates/app_update_models.dart';

/// Las 3 propuestas de icono seleccionables por los beta testers en Ajustes.
enum AppIconOption {
  optionA(
    id: 'option_a',
    label: 'Pulso M',
    assetPath: 'assets/branding/logo_option_a.png',
  ),
  optionB(
    id: 'option_b',
    label: 'Libreta',
    assetPath: 'assets/branding/logo_option_b.png',
  ),
  optionC(
    id: 'option_c',
    label: 'Escudo',
    assetPath: 'assets/branding/logo_option_c.png',
  );

  const AppIconOption({
    required this.id,
    required this.label,
    required this.assetPath,
  });

  final String id;
  final String label;
  final String assetPath;

  static AppIconOption fromId(String? raw) {
    for (final opt in values) {
      if (opt.id == raw) return opt;
    }
    return AppIconOption.optionA;
  }
}

/// Servicio ligero para leer/cambiar el icono activo en Android vía
/// `MethodChannel('mednexo/app_icon')` y enviar el evento anónimo
/// `app_icon_selected` a `POST /v1/telemetry/events` cuando la telemetría está
/// habilitada.
class AppIconService {
  AppIconService({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('mednexo/app_icon');

  static const String _prefKey = 'mednexo.ui.selected_icon_id';

  final MethodChannel _channel;

  bool get isAndroidSupported => !kIsWeb && Platform.isAndroid;

  Future<AppIconOption> loadActiveIcon() async {
    if (isAndroidSupported) {
      try {
        final raw = await _channel.invokeMethod<String>('getActiveIcon');
        if (raw != null && raw.isNotEmpty) {
          return AppIconOption.fromId(raw);
        }
      } catch (_) {
        // Fallback a SharedPreferences si el canal no está disponible.
      }
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      return AppIconOption.fromId(prefs.getString(_prefKey));
    } catch (_) {
      return AppIconOption.optionA;
    }
  }

  Future<bool> setActiveIcon(AppIconOption option) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefKey, option.id);
    } catch (_) {}

    if (!isAndroidSupported) return true;
    try {
      await _channel.invokeMethod<String>(
        'setActiveIcon',
        {'iconId': option.id},
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<String> _getOsMajor() async {
    if (!isAndroidSupported) return '14';
    try {
      final raw = await _channel.invokeMethod<String>('getAndroidOsMajor');
      if (raw != null && RegExp(r'^\d{1,3}$').hasMatch(raw)) {
        return raw;
      }
    } catch (_) {}
    return '14';
  }

  /// Envía `app_icon_selected` a `POST /v1/telemetry/events` respetando el
  /// interruptor de `PrivacySettings.analyticsOptIn`. Nunca falla de forma
  /// visible ni incluye datos clínicos o PII.
  Future<bool> sendIconTelemetry({
    required AppIconOption option,
    required Session session,
    required PrivacySettings? privacy,
    InstalledAppVersion? installedVersion,
  }) async {
    if (privacy != null && !privacy.analyticsOptIn) return false;
    if (!session.isAuthenticated) return false;

    final osMajor = await _getOsMajor();
    final versionName = installedVersion?.versionName ?? '0.2.2';
    final buildNumber = installedVersion?.buildNumber ?? 5;

    return session.api.sendTelemetryEvents([
      {
        'event_id': UuidV7.generate(),
        'event_name': 'app_icon_selected',
        'occurred_at': DateTime.now().toUtc().toIso8601String(),
        'app_version': versionName,
        'build_number': buildNumber > 0 ? buildNumber : 5,
        'platform': 'android',
        'os_major': osMajor,
        'ram_bucket': 'unknown',
        'properties': {
          'icon_id': option.id,
        },
      },
    ]);
  }
}
