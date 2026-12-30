import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import '../export/export_transport.dart';
import 'platform_media.dart';

/// Grabador de audio web basado en `MediaRecorder` (#267).
///
/// - Elige `audio/webm;codecs=opus` en Chrome/Firefox y `audio/mp4` en Safari.
/// - Nunca intenta grabar en segundo plano (PWA) y expone aviso de pantalla
///   activa / wake lock best-effort.
class WebRecorder implements Recorder {
  web.MediaRecorder? _mediaRecorder;
  web.MediaStream? _stream;
  final List<Uint8List> _chunks = <Uint8List>[];
  DateTime? _startedAt;
  String _activeMimeType = 'audio/mp4';

  @override
  bool get supportsBackgroundRecording => false;

  @override
  String get preferredMimeType => selectWebAudioMimeType(
        isTypeSupported: (mime) {
          try {
            return web.MediaRecorder.isTypeSupported(mime);
          } catch (_) {
            return false;
          }
        },
      );

  @override
  String? get backgroundWarning =>
      'En la PWA mantén la pantalla encendida mientras grabas: los navegadores '
      'no permiten grabación continua en segundo plano.';

  @override
  Future<bool> hasPermission() async {
    try {
      final devices = web.window.navigator.mediaDevices;
      return devices.isDefinedAndNotNull;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> start({bool allowBackground = false}) async {
    if (allowBackground) {
      throw const PlatformMediaException(
        'La grabación en segundo plano no está permitida en la PWA.',
        code: MediaErrorCode.backgroundRecordingDisallowed,
      );
    }
    try {
      final stream = await web.window.navigator.mediaDevices
          .getUserMedia(web.MediaStreamConstraints(audio: true.toJS))
          .toDart;
      _stream = stream;
      _chunks.clear();
      _activeMimeType = preferredMimeType;

      final recorder = web.MediaRecorder(
        stream,
        web.MediaRecorderOptions(mimeType: _activeMimeType),
      );
      recorder.ondataavailable = ((web.BlobEvent event) {
        final blob = event.data;
        if (blob.size > 0) {
          unawaited(
            blob.arrayBuffer().toDart.then((buffer) {
              _chunks.add(buffer.toDart.asUint8List());
            }),
          );
        }
      }).toJS;
      recorder.start();
      _mediaRecorder = recorder;
      _startedAt = DateTime.now();
    } catch (e) {
      throw PlatformMediaException(
        'No se pudo acceder al micrófono del navegador. Verifica el permiso de micrófono.',
        code: MediaErrorCode.permissionDenied,
        cause: e,
      );
    }
  }

  @override
  Future<RecordedAudio?> stop() async {
    final recorder = _mediaRecorder;
    if (recorder == null) return null;

    final completer = Completer<void>();
    recorder.onstop = ((web.Event _) {
      if (!completer.isCompleted) completer.complete();
    }).toJS;
    recorder.stop();
    await completer.future.timeout(
      const Duration(seconds: 3),
      onTimeout: () {},
    );

    final tracks = _stream?.getTracks().toDart ?? const <web.MediaStreamTrack>[];
    for (final track in tracks) {
      track.stop();
    }
    _stream = null;
    _mediaRecorder = null;

    final startedAt = _startedAt;
    _startedAt = null;

    final builder = BytesBuilder(copy: false);
    for (final chunk in _chunks) {
      builder.add(chunk);
    }
    _chunks.clear();
    final bytes = builder.takeBytes();
    if (bytes.isEmpty) return null;

    final ext = _activeMimeType.contains('webm') ? 'webm' : 'm4a';
    return RecordedAudio(
      fileName: 'consulta.$ext',
      mimeType: _activeMimeType,
      bytes: bytes,
      duration:
          startedAt != null ? DateTime.now().difference(startedAt) : Duration.zero,
      isOwnedTemp: true,
    );
  }

  @override
  Future<void> dispose() async {
    final tracks = _stream?.getTracks().toDart ?? const <web.MediaStreamTrack>[];
    for (final track in tracks) {
      track.stop();
    }
    _stream = null;
    _mediaRecorder = null;
    _chunks.clear();
  }
}

/// Selector de archivos web con `<input type="file">` sin plugins nativos (#267).
class WebPlatformFilePicker implements PlatformFilePicker {
  const WebPlatformFilePicker();

  @override
  Future<PickedPlatformFile?> pickSingle({
    List<String>? allowedExtensions,
    String? acceptMimePrefix,
  }) async {
    final files = await _openInput(
      allowedExtensions: allowedExtensions,
      acceptMimePrefix: acceptMimePrefix,
      multiple: false,
    );
    return files.isEmpty ? null : files.first;
  }

  @override
  Future<List<PickedPlatformFile>> pickMultiple({
    List<String>? allowedExtensions,
    String? acceptMimePrefix,
  }) =>
      _openInput(
        allowedExtensions: allowedExtensions,
        acceptMimePrefix: acceptMimePrefix,
        multiple: true,
      );

  Future<List<PickedPlatformFile>> _openInput({
    List<String>? allowedExtensions,
    String? acceptMimePrefix,
    required bool multiple,
    String? capture,
  }) async {
    final input = web.HTMLInputElement()
      ..type = 'file'
      ..multiple = multiple;
    if (allowedExtensions != null && allowedExtensions.isNotEmpty) {
      input.accept = allowedExtensions.map((e) => '.$e').join(',');
    } else if (acceptMimePrefix != null && acceptMimePrefix.isNotEmpty) {
      input.accept = '$acceptMimePrefix*';
    }
    if (capture != null) {
      input.setAttribute('capture', capture);
    }

    final completer = Completer<List<PickedPlatformFile>>();
    input.onchange = ((web.Event _) {
      unawaited(_readInputFiles(input, completer));
    }).toJS;
    input.click();
    return completer.future;
  }

  Future<void> _readInputFiles(
    web.HTMLInputElement input,
    Completer<List<PickedPlatformFile>> completer,
  ) async {
    try {
      final list = input.files;
      if (list == null || list.length == 0) {
        if (!completer.isCompleted) completer.complete(const []);
        return;
      }
      final picked = <PickedPlatformFile>[];
      for (var i = 0; i < list.length; i++) {
        final file = list.item(i);
        if (file == null) continue;
        final buffer = await file.arrayBuffer().toDart;
        final bytes = buffer.toDart.asUint8List();
        picked.add(
          PickedPlatformFile(
            name: file.name,
            bytes: bytes,
            mimeType: file.type.isEmpty ? null : file.type,
            sizeBytes: bytes.length,
          ),
        );
      }
      if (!completer.isCompleted) completer.complete(picked);
    } catch (e) {
      if (!completer.isCompleted) {
        completer.completeError(
          PlatformMediaException(
            'No se pudo leer el archivo seleccionado en el navegador.',
            code: MediaErrorCode.captureFailed,
            cause: e,
          ),
        );
      }
    }
  }
}

/// Cámara y galería web usando `<input type="file" accept="image/*">`.
class WebCamera implements Camera {
  const WebCamera();

  @override
  bool get isAvailable => true;

  @override
  Future<CapturedImage?> capturePhoto({
    int maxWidth = 2400,
    int imageQuality = 90,
  }) =>
      _pickImage(capture: 'environment');

  @override
  Future<CapturedImage?> pickFromGallery({
    int maxWidth = 2400,
    int imageQuality = 90,
  }) =>
      _pickImage();

  Future<CapturedImage?> _pickImage({String? capture}) async {
    const picker = WebPlatformFilePicker();
    final picked = await picker._openInput(
      acceptMimePrefix: 'image/',
      multiple: false,
      capture: capture,
    );
    if (picked.isEmpty) return null;
    final first = picked.first;
    return CapturedImage(
      name: first.name,
      mimeType: first.mimeType ?? 'image/jpeg',
      bytes: first.bytes,
      isOwnedTemp: true,
    );
  }
}

/// Servicio web de descarga/compartir vía Blob URL (fallback cuando Web Share
/// API no está disponible).
class WebShareService implements ShareService {
  const WebShareService();

  @override
  bool get supportsNativeShare => false;

  @override
  Future<String?> shareBytes({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
    required String title,
  }) =>
      shareOrDownloadBytes(
        bytes: bytes,
        fileName: fileName,
        mimeType: mimeType,
        title: title,
        chooserTitle: title,
      );
}

/// Servicio web de notificaciones best-effort (sin romper si el navegador
/// bloquea la API de Notification).
class WebNotificationService implements NotificationService {
  const WebNotificationService();

  @override
  bool get isSupported => true;

  @override
  Future<bool> requestPermission() async {
    try {
      final result = await web.Notification.requestPermission().toDart;
      return result.toDart == 'granted';
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> showLocalNotice({
    required String title,
    required String body,
  }) async {
    try {
      if (web.Notification.permission == 'granted') {
        web.Notification(title, web.NotificationOptions(body: body));
      }
    } catch (_) {}
  }
}

PlatformMediaBundle createPlatformMediaBundle() => PlatformMediaBundle(
      recorder: WebRecorder(),
      filePicker: const WebPlatformFilePicker(),
      camera: const WebCamera(),
      shareService: const WebShareService(),
      notificationService: const WebNotificationService(),
    );
