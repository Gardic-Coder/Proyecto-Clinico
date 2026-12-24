import 'dart:typed_data';

/// Códigos de error accionables para captura, archivos, cámara y compartir (#267).
enum MediaErrorCode {
  permissionDenied,
  cancelled,
  unsupported,
  backgroundRecordingDisallowed,
  captureFailed,
}

/// Excepción neutral de plataforma para servicios de captura y media (#267).
class PlatformMediaException implements Exception {
  const PlatformMediaException(
    this.message, {
    required this.code,
    this.cause,
  });

  final String message;
  final MediaErrorCode code;
  final Object? cause;

  @override
  String toString() => message;
}

/// Audio grabado por [Recorder]. En nativo incluye [path]; en web incluye [bytes].
class RecordedAudio {
  const RecordedAudio({
    required this.fileName,
    required this.mimeType,
    this.path,
    this.bytes,
    this.duration = Duration.zero,
    this.isOwnedTemp = true,
  });

  final String fileName;
  final String mimeType;
  final String? path;
  final Uint8List? bytes;
  final Duration duration;
  final bool isOwnedTemp;

  bool get hasBytes => bytes != null && bytes!.isNotEmpty;
}

/// Archivo seleccionado por [PlatformFilePicker].
class PickedPlatformFile {
  const PickedPlatformFile({
    required this.name,
    this.path,
    this.bytes,
    this.mimeType,
    this.sizeBytes,
  });

  final String name;
  final String? path;
  final Uint8List? bytes;
  final String? mimeType;
  final int? sizeBytes;
}

/// Imagen capturada desde cámara o galería por [Camera].
class CapturedImage {
  const CapturedImage({
    required this.name,
    required this.mimeType,
    this.path,
    this.bytes,
    this.isOwnedTemp = false,
  });

  final String name;
  final String mimeType;
  final String? path;
  final Uint8List? bytes;
  final bool isOwnedTemp;
}

/// Contrato neutral de grabación de audio por plataforma (#267).
///
/// - Nativo: `record` (WAV 16 kHz mono).
/// - Web/PWA: `MediaRecorder` (`audio/mp4` en Safari, `audio/webm;codecs=opus`
///   en Chrome/Firefox), sin grabación en background y con aviso de wake lock.
abstract interface class Recorder {
  bool get supportsBackgroundRecording;

  String get preferredMimeType;

  /// Aviso visible para la UI cuando no hay soporte en segundo plano (PWA).
  String? get backgroundWarning;

  Future<bool> hasPermission();

  /// Inicia la grabación. Si [allowBackground] es `true` y la plataforma no
  /// soporta grabación en segundo plano, lanza [PlatformMediaException] con
  /// [MediaErrorCode.backgroundRecordingDisallowed].
  Future<void> start({bool allowBackground = false});

  Future<RecordedAudio?> stop();

  Future<void> dispose();
}

/// Contrato neutral para selección de archivos (#267).
abstract interface class PlatformFilePicker {
  Future<PickedPlatformFile?> pickSingle({
    List<String>? allowedExtensions,
    String? acceptMimePrefix,
  });

  Future<List<PickedPlatformFile>> pickMultiple({
    List<String>? allowedExtensions,
    String? acceptMimePrefix,
  });
}

/// Contrato neutral para captura fotográfica y galería (#267).
abstract interface class Camera {
  bool get isAvailable;

  Future<CapturedImage?> capturePhoto({
    int maxWidth = 2400,
    int imageQuality = 90,
  });

  Future<CapturedImage?> pickFromGallery({
    int maxWidth = 2400,
    int imageQuality = 90,
  });
}

/// Contrato neutral para compartir o descargar archivos generados (#267).
abstract interface class ShareService {
  bool get supportsNativeShare;

  Future<String?> shareBytes({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
    required String title,
  });
}

/// Contrato neutral para notificaciones locales / avisos del SO (#267).
abstract interface class NotificationService {
  bool get isSupported;

  Future<bool> requestPermission();

  Future<void> showLocalNotice({
    required String title,
    required String body,
  });
}

/// Agrupa todos los adaptadores de media y captura resueltos por plataforma.
class PlatformMediaBundle {
  const PlatformMediaBundle({
    required this.recorder,
    required this.filePicker,
    required this.camera,
    required this.shareService,
    required this.notificationService,
  });

  final Recorder recorder;
  final PlatformFilePicker filePicker;
  final Camera camera;
  final ShareService shareService;
  final NotificationService notificationService;
}

/// Selección pura de tipo MIME para `MediaRecorder` en navegadores web (#267).
///
/// Prioriza `audio/webm;codecs=opus` (Chrome/Edge/Firefox) y cae a
/// `audio/mp4` (Safari iOS/macOS) o `audio/webm`.
String selectWebAudioMimeType({
  required bool Function(String mimeType) isTypeSupported,
}) {
  const candidates = <String>[
    'audio/webm;codecs=opus',
    'audio/mp4',
    'audio/mp4;codecs=mp4a.40.2',
    'audio/webm',
  ];
  for (final candidate in candidates) {
    if (isTypeSupported(candidate)) return candidate;
  }
  return 'audio/mp4';
}
