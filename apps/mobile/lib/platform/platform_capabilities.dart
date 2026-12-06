/// Capacidades que la app puede asumir en cada plataforma.
///
/// No se consulta `kIsWeb` desde la UI: el bootstrap elige la implementación y
/// expone esta matriz a las capas que necesiten decidir una ruta.
class PlatformCapabilities {
  const PlatformCapabilities({
    required this.localAi,
    required this.serverAi,
    required this.localDb,
    required this.cloudSync,
    required this.dlc,
    required this.backgroundRecording,
    required this.share,
  });

  /// OCR, ASR, embeddings y mapeo de campos en el dispositivo.
  final bool localAi;

  /// IA de servidor (OCR/ASR, RAG, mapeo complejo).
  final bool serverAi;

  /// Base de datos clínica local cifrada (SQLCipher).
  final bool localDb;

  /// Sincronización con blobs cifrados en nube.
  final bool cloudSync;

  /// Paquete Offline Plus descargable.
  final bool dlc;

  /// Grabación de audio en segundo plano.
  final bool backgroundRecording;

  /// Compartir nativo del sistema operativo.
  final bool share;

  /// Android/iOS completos.
  static const PlatformCapabilities native = PlatformCapabilities(
    localAi: true,
    serverAi: true,
    localDb: true,
    cloudSync: true,
    dlc: true,
    backgroundRecording: true,
    share: true,
  );

  /// PWA/Flutter Web: sin IA local, sin SQLCipher y sin DLC.
  static const PlatformCapabilities web = PlatformCapabilities(
    localAi: false,
    serverAi: true,
    localDb: false,
    cloudSync: true,
    dlc: false,
    backgroundRecording: false,
    share: false,
  );
}
