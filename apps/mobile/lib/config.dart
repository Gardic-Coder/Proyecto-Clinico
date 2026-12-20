import 'package:flutter/foundation.dart';

import 'api/server_url.dart';

/// Configuración de compilación.
///
/// Por defecto apunta al servidor público de la beta cerrada
/// (`https://mednexo-api.gardic-coder.dev`). En builds debug se puede apuntar
/// a un emulador o a un túnel local:
///
///   `flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8080`
///   `adb reverse tcp:8080 tcp:8080` + `http://127.0.0.1:8080`
///
/// En release solo se acepta `https` contra el dominio de producción; un
/// `--dart-define` con otro host o `http` se ignora y se usa el default (#124).
class AppConfig {
  const AppConfig._();

  static const String apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: ServerUrl.productionBaseUrl,
  );

  /// Client ID del cliente **Web** en Google Cloud OAuth (`serverClientId`
  /// para `google_sign_in` 7.x). Cuando está vacío, el botón de Google
  /// permanece oculto.
  static const String googleServerClientId = String.fromEnvironment(
    'GOOGLE_SERVER_CLIENT_ID',
    defaultValue: '',
  );

  /// Permite mostrar el selector manual de URL del servidor en la pantalla de
  /// inicio de sesión. Solo puede activarse en builds debug: en release la
  /// constante [kDebugMode] es `false` y `--dart-define` no tiene efecto.
  static const bool allowServerOverride =
      kDebugMode &&
      bool.fromEnvironment(
        'ALLOW_SERVER_OVERRIDE',
        defaultValue: false,
      );

  /// Habilita el botón de funciones de IA (foto/audio) dentro de Notas y
  /// los ajustes de IA. Apagado por defecto hasta la integración de Ola 3.
  static const bool enableAiCapture = bool.fromEnvironment(
    'ENABLE_AI_CAPTURE',
    defaultValue: false,
  );

  /// Habilita el envío real contra `POST /v1/auth/password-reset/*` una vez
  /// desplegada la Issue #97 en el backend. Mientras sea `false`, la pantalla
  /// de recuperación muestra la vista previa del flujo e indica que estará
  /// disponible próximamente.
  static const bool enablePasswordRecovery = bool.fromEnvironment(
    'ENABLE_PASSWORD_RECOVERY',
    defaultValue: false,
  );

  /// Habilita la pestaña de Calculadoras clínicas en el shell principal.
  /// Oculta temporalmente en la beta enfocada en notas médicas.
  static const bool enableCalculators = bool.fromEnvironment(
    'ENABLE_CALCULATORS',
    defaultValue: false,
  );

  /// URL pública del manifiesto OTA para actualizaciones de APK en Android
  /// (alojado en GitHub Releases del repositorio público de distribución).
  static const String otaManifestUrl = String.fromEnvironment(
    'OTA_MANIFEST_URL',
    defaultValue:
        'https://github.com/Gardic-Coder/mednexo-releases/releases/latest/download/latest.json',
  );

  /// Cada cuánto se consulta el estado de un trabajo en curso.
  static const Duration pollInterval = Duration(milliseconds: 900);

  /// Tiempo máximo de espera de un trabajo (ASR puede tardar minutos).
  static const Duration pollTimeout = Duration(minutes: 10);
}
