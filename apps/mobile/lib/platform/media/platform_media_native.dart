import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../export/export_transport.dart';
import 'platform_media.dart';

/// Grabador nativo basado en `package:record` (WAV 16 kHz mono).
class NativeRecorder implements Recorder {
  NativeRecorder({AudioRecorder? recorder}) : _injectedRecorder = recorder;

  final AudioRecorder? _injectedRecorder;
  AudioRecorder? _recorder;
  DateTime? _startedAt;
  String? _currentPath;

  AudioRecorder _ensureRecorder() =>
      _recorder ??= _injectedRecorder ?? AudioRecorder();

  @override
  bool get supportsBackgroundRecording => true;

  @override
  String get preferredMimeType => 'audio/wav';

  @override
  String? get backgroundWarning => null;

  @override
  Future<bool> hasPermission() => _ensureRecorder().hasPermission();

  @override
  Future<void> start({bool allowBackground = false}) async {
    final recorder = _ensureRecorder();
    if (!await recorder.hasPermission()) {
      throw const PlatformMediaException(
        'Permiso de micrófono denegado. Habilítalo en los ajustes del dispositivo.',
        code: MediaErrorCode.permissionDenied,
      );
    }
    try {
      final dir = await getTemporaryDirectory();
      final path =
          '${dir.path}/mednexo-${DateTime.now().millisecondsSinceEpoch}.wav';
      await recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.wav,
          sampleRate: 16000,
          numChannels: 1,
        ),
        path: path,
      );
      _currentPath = path;
      _startedAt = DateTime.now();
    } catch (e) {
      throw PlatformMediaException(
        'No se pudo iniciar la grabación de audio: $e',
        code: MediaErrorCode.captureFailed,
        cause: e,
      );
    }
  }

  @override
  Future<RecordedAudio?> stop() async {
    final recorder = _recorder;
    if (recorder == null) return null;
    final path = await recorder.stop() ?? _currentPath;
    final startedAt = _startedAt;
    _startedAt = null;
    _currentPath = null;
    if (path == null || path.isEmpty) return null;
    return RecordedAudio(
      fileName: 'consulta.wav',
      mimeType: preferredMimeType,
      path: path,
      duration:
          startedAt != null ? DateTime.now().difference(startedAt) : Duration.zero,
      isOwnedTemp: true,
    );
  }

  @override
  Future<void> dispose() async {
    await _recorder?.dispose();
    _recorder = null;
  }
}

/// Selector de archivos nativo basado en `package:file_picker`.
class NativePlatformFilePicker implements PlatformFilePicker {
  const NativePlatformFilePicker();

  @override
  Future<PickedPlatformFile?> pickSingle({
    List<String>? allowedExtensions,
    String? acceptMimePrefix,
  }) async {
    final results = await _pick(
      allowedExtensions: allowedExtensions,
      allowMultiple: false,
    );
    return results.isEmpty ? null : results.first;
  }

  @override
  Future<List<PickedPlatformFile>> pickMultiple({
    List<String>? allowedExtensions,
    String? acceptMimePrefix,
  }) =>
      _pick(
        allowedExtensions: allowedExtensions,
        allowMultiple: true,
      );

  Future<List<PickedPlatformFile>> _pick({
    List<String>? allowedExtensions,
    required bool allowMultiple,
  }) async {
    try {
      final hasExt = allowedExtensions != null && allowedExtensions.isNotEmpty;
      final files = await FilePicker.pickFiles(
        type: hasExt ? FileType.custom : FileType.any,
        allowedExtensions: hasExt ? allowedExtensions : null,
      );
      final selected = allowMultiple ? files : files.take(1);
      final result = <PickedPlatformFile>[];
      for (final f in selected) {
        result.add(
          PickedPlatformFile(
            name: f.name,
            path: f.path,
          ),
        );
      }
      return result;
    } catch (e) {
      throw PlatformMediaException(
        'No se pudo seleccionar el archivo: $e',
        code: MediaErrorCode.captureFailed,
        cause: e,
      );
    }
  }
}

/// Cámara y galería nativas basadas en `package:image_picker`.
class NativeCamera implements Camera {
  NativeCamera({ImagePicker? picker}) : _picker = picker ?? ImagePicker();

  final ImagePicker _picker;

  @override
  bool get isAvailable => true;

  @override
  Future<CapturedImage?> capturePhoto({
    int maxWidth = 2400,
    int imageQuality = 90,
  }) =>
      _pick(
        source: ImageSource.camera,
        maxWidth: maxWidth,
        imageQuality: imageQuality,
        owned: true,
      );

  @override
  Future<CapturedImage?> pickFromGallery({
    int maxWidth = 2400,
    int imageQuality = 90,
  }) =>
      _pick(
        source: ImageSource.gallery,
        maxWidth: maxWidth,
        imageQuality: imageQuality,
        owned: false,
      );

  Future<CapturedImage?> _pick({
    required ImageSource source,
    required int maxWidth,
    required int imageQuality,
    required bool owned,
  }) async {
    try {
      final picked = await _picker.pickImage(
        source: source,
        maxWidth: maxWidth.toDouble(),
        imageQuality: imageQuality,
      );
      if (picked == null) return null;
      return CapturedImage(
        name: picked.name,
        mimeType: 'image/jpeg',
        path: picked.path,
        isOwnedTemp: owned,
      );
    } catch (e) {
      throw PlatformMediaException(
        'No se pudo obtener la imagen: $e',
        code: MediaErrorCode.captureFailed,
        cause: e,
      );
    }
  }
}

/// Servicio nativo de compartir archivos vía el canal de exportación existente.
class NativeShareService implements ShareService {
  const NativeShareService();

  @override
  bool get supportsNativeShare => isAndroidNative;

  @override
  Future<String?> shareBytes({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
    required String title,
  }) async {
    try {
      return await shareOrDownloadBytes(
        bytes: bytes,
        fileName: fileName,
        mimeType: mimeType,
        title: title,
        chooserTitle: title,
      );
    } catch (e) {
      throw PlatformMediaException(
        'No se pudo compartir el archivo: $e',
        code: MediaErrorCode.captureFailed,
        cause: e,
      );
    }
  }
}

/// Adaptador nativo de avisos locales (sin dependencias extra en MVP).
class NativeNotificationService implements NotificationService {
  const NativeNotificationService();

  @override
  bool get isSupported => true;

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<void> showLocalNotice({
    required String title,
    required String body,
  }) async {}
}

PlatformMediaBundle createPlatformMediaBundle() => PlatformMediaBundle(
      recorder: NativeRecorder(),
      filePicker: const NativePlatformFilePicker(),
      camera: NativeCamera(),
      shareService: const NativeShareService(),
      notificationService: const NativeNotificationService(),
    );
