/// Configuración de compilación.
///
/// Por defecto apunta al servidor público de la beta cerrada
/// (`https://mednexo-api.gardic-coder.dev`). Cualquier desarrollador puede
/// sobreescribir la URL para pruebas locales pasando `--dart-define`:
///
///   `flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8080`
///   `flutter run --dart-define=API_BASE_URL=http://192.168.1.10:8080`
class AppConfig {
  const AppConfig._();

  static const String apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://mednexo-api.gardic-coder.dev',
  );

  /// Client ID del cliente **Web** en Google Cloud OAuth (`serverClientId`
  /// para `google_sign_in` 7.x). Cuando está vacío, el botón de Google
  /// permanece oculto.
  static const String googleServerClientId = String.fromEnvironment(
    'GOOGLE_SERVER_CLIENT_ID',
    defaultValue: '',
  );

  /// Permite mostrar el selector manual de URL del servidor en la pantalla de
  /// inicio de sesión. Apagado por defecto para la beta cerrada y producción;
  /// activar únicamente en desarrollo local con
  /// `--dart-define=ALLOW_SERVER_OVERRIDE=true`.
  static const bool allowServerOverride = bool.fromEnvironment(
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

  /// Cada cuánto se consulta el estado de un trabajo en curso.
  static const Duration pollInterval = Duration(milliseconds: 900);

  /// Tiempo máximo de espera de un trabajo (ASR puede tardar minutos).
  static const Duration pollTimeout = Duration(minutes: 10);
}
