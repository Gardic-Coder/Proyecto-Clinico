/// Estrategia de entrada de voz para una captura de audio o texto.
enum AsrPlan {
  /// Dictado del teclado del sistema/bavegador. Siempre disponible y sin
  /// descargas; es la opción principal de la app.
  nativeDictation,

  /// Whisper local descargado explícitamente en Android/iOS.
  localWhisper,

  /// Envío del audio al servidor (PWA o nativo sin modelo local).
  server,
}

/// Reglas puras de selección ASR (#28).
class AsrPolicy {
  const AsrPolicy._();

  static AsrPlan resolve({
    required bool localRequested,
    required bool localSupported,
    required bool modelDownloaded,
    required bool serverAvailable,
  }) {
    if (localRequested && localSupported && modelDownloaded) {
      return AsrPlan.localWhisper;
    }
    if (serverAvailable) return AsrPlan.server;
    return AsrPlan.nativeDictation;
  }

  /// Mensaje breve para el usuario cuando se hace fallback.
  static String? fallbackReason({
    required bool localRequested,
    required bool localSupported,
    required bool modelDownloaded,
  }) {
    if (!localRequested) return null;
    if (!localSupported) {
      return 'El modelo local no está disponible en esta plataforma; '
          'se usará el servidor o el dictado del teclado.';
    }
    if (!modelDownloaded) {
      return 'El modelo local no está descargado; se usará el servidor.';
    }
    return null;
  }
}
