/// Configuración de compilación.
///
/// El host por defecto es el emulador de Android: 10.0.2.2 apunta al localhost
/// de la máquina anfitriona. En un dispositivo físico usa:
///
///   flutter run --dart-define=API_BASE_URL=http://192.168.1.10:8080
class AppConfig {
  const AppConfig._();

  static const String apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://10.0.2.2:8080',
  );

  /// Habilita el botón de funciones de IA (foto/audio) dentro de Notas y
  /// los ajustes de IA. Apagado por defecto hasta la integración de Ola 3.
  static const bool enableAiCapture = bool.fromEnvironment(
    'ENABLE_AI_CAPTURE',
    defaultValue: false,
  );

  /// Cada cuánto se consulta el estado de un trabajo en curso.
  static const Duration pollInterval = Duration(milliseconds: 900);

  /// Tiempo máximo de espera de un trabajo (ASR puede tardar minutos).
  static const Duration pollTimeout = Duration(minutes: 10);
}
