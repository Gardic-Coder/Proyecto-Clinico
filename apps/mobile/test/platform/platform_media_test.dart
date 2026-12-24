import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/platform/platforms.dart';

void main() {
  group('PlatformMediaBundle y contratos de captura (#267)', () {
    test('PlatformBackend nativo expone Recorder, FilePicker, Camera, Share y Notification',
        () {
      final backend = createPlatformBackend();
      addTearDown(backend.clinicalStorage.dispose);

      final media = backend.media;
      expect(media, isNotNull);
      expect(media!.recorder.supportsBackgroundRecording, isTrue);
      expect(media.recorder.preferredMimeType, 'audio/wav');
      expect(media.recorder.backgroundWarning, isNull);
      expect(media.camera.isAvailable, isTrue);
      expect(media.notificationService.isSupported, isTrue);
    });

    test('selectWebAudioMimeType elige WebM/Opus en Chrome y MP4/AAC en Safari',
        () {
      final chromeMime = selectWebAudioMimeType(
        isTypeSupported: (mime) => mime == 'audio/webm;codecs=opus',
      );
      expect(chromeMime, 'audio/webm;codecs=opus');

      final safariMime = selectWebAudioMimeType(
        isTypeSupported: (mime) => mime == 'audio/mp4',
      );
      expect(safariMime, 'audio/mp4');

      final fallbackMime = selectWebAudioMimeType(
        isTypeSupported: (_) => false,
      );
      expect(fallbackMime, 'audio/mp4');
    });

    test('FakePwaRecorder bloquea grabación en segundo plano y expone aviso',
        () async {
      final pwaRecorder = _FakePwaRecorder();

      expect(pwaRecorder.supportsBackgroundRecording, isFalse);
      expect(pwaRecorder.backgroundWarning, isNotNull);

      await expectLater(
        pwaRecorder.start(allowBackground: true),
        throwsA(
          isA<PlatformMediaException>().having(
            (e) => e.code,
            'code',
            MediaErrorCode.backgroundRecordingDisallowed,
          ),
        ),
      );

      await pwaRecorder.start(allowBackground: false);
      final recorded = await pwaRecorder.stop();
      expect(recorded, isNotNull);
      expect(recorded!.hasBytes, isTrue);
      expect(recorded.mimeType, 'audio/mp4');
    });

    test('errores accionables de permiso denegado en fakes de captura y cámara',
        () async {
      final deniedRecorder = _FakePwaRecorder(denyPermission: true);
      expect(await deniedRecorder.hasPermission(), isFalse);
      await expectLater(
        deniedRecorder.start(),
        throwsA(
          isA<PlatformMediaException>().having(
            (e) => e.code,
            'code',
            MediaErrorCode.permissionDenied,
          ),
        ),
      );

      final fakeCamera = _FakeCamera();
      final photo = await fakeCamera.capturePhoto();
      expect(photo, isNotNull);
      expect(photo!.mimeType, 'image/jpeg');

      final fakePicker = _FakeFilePicker();
      final single = await fakePicker.pickSingle(allowedExtensions: ['pdf']);
      expect(single?.name, 'epicrisis.pdf');
    });

    test('platform_media_web.dart nunca importa plugins nativos ni dart:io',
        () async {
      final directiveLines =
          (await File('lib/platform/media/platform_media_web.dart')
                  .readAsLines())
              .where((line) {
                final t = line.trim();
                return t.startsWith('import ') || t.startsWith('export ');
              })
              .join('\n');

      for (final forbidden in const [
        'dart:io',
        'package:record',
        'package:file_picker',
        'package:image_picker',
        'package:path_provider',
      ]) {
        expect(
          directiveLines,
          isNot(contains(forbidden)),
          reason: 'platform_media_web.dart no debe importar $forbidden',
        );
      }
    });
  });
}

class _FakePwaRecorder implements Recorder {
  _FakePwaRecorder({this.denyPermission = false});

  final bool denyPermission;
  bool _recording = false;

  @override
  bool get supportsBackgroundRecording => false;

  @override
  String get preferredMimeType => 'audio/mp4';

  @override
  String? get backgroundWarning => 'Mantén la pantalla activa en PWA.';

  @override
  Future<bool> hasPermission() async => !denyPermission;

  @override
  Future<void> start({bool allowBackground = false}) async {
    if (allowBackground) {
      throw const PlatformMediaException(
        'No se permite grabación en segundo plano en PWA.',
        code: MediaErrorCode.backgroundRecordingDisallowed,
      );
    }
    if (denyPermission) {
      throw const PlatformMediaException(
        'Permiso de micrófono denegado.',
        code: MediaErrorCode.permissionDenied,
      );
    }
    _recording = true;
  }

  @override
  Future<RecordedAudio?> stop() async {
    if (!_recording) return null;
    _recording = false;
    return RecordedAudio(
      fileName: 'consulta.m4a',
      mimeType: preferredMimeType,
      bytes: Uint8List.fromList([1, 2, 3, 4]),
      duration: const Duration(seconds: 4),
    );
  }

  @override
  Future<void> dispose() async => _recording = false;
}

class _FakeCamera implements Camera {
  @override
  bool get isAvailable => true;

  @override
  Future<CapturedImage?> capturePhoto({
    int maxWidth = 2400,
    int imageQuality = 90,
  }) async =>
      CapturedImage(
        name: 'foto.jpg',
        mimeType: 'image/jpeg',
        bytes: Uint8List.fromList([0xff, 0xd8, 0xff]),
        isOwnedTemp: true,
      );

  @override
  Future<CapturedImage?> pickFromGallery({
    int maxWidth = 2400,
    int imageQuality = 90,
  }) async =>
      capturePhoto(maxWidth: maxWidth, imageQuality: imageQuality);
}

class _FakeFilePicker implements PlatformFilePicker {
  @override
  Future<PickedPlatformFile?> pickSingle({
    List<String>? allowedExtensions,
    String? acceptMimePrefix,
  }) async =>
      PickedPlatformFile(
        name: 'epicrisis.pdf',
        bytes: Uint8List.fromList([0x25, 0x50, 0x44, 0x46]),
        mimeType: 'application/pdf',
        sizeBytes: 4,
      );

  @override
  Future<List<PickedPlatformFile>> pickMultiple({
    List<String>? allowedExtensions,
    String? acceptMimePrefix,
  }) async =>
      [(await pickSingle())!];
}
