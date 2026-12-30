import 'dart:io';

import '../../ai/local_asr_service.dart';
import '../../ai/local_ocr_service.dart';
import '../platform_capabilities.dart';
import 'ai_backends.dart';
import 'capability_registry.dart';

/// Adaptador nativo de [OcrBackend] sobre ML Kit on-device.
class NativeLocalOcrBackend implements OcrBackend {
  NativeLocalOcrBackend({LocalOcrService? service}) : _injected = service;

  final LocalOcrService? _injected;
  LocalOcrService? _owned;

  LocalOcrService _ensure() => _injected ?? (_owned ??= LocalOcrService());

  @override
  AiBackendKind get kind => AiBackendKind.localOnDevice;

  @override
  bool get requiresNetwork => false;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<OcrOutput> recognize(OcrRequest request) async {
    final path = request.filePath;
    if (path == null || path.isEmpty) {
      throw const AiBackendException(
        'NativeLocalOcrBackend requiere filePath local.',
        code: 'missing_file_path',
      );
    }
    final result = await _ensure().recognizeFile(
      File(path),
      config: LocalOcrConfig(enhanceContrast: request.enhanceContrast),
      page: request.page,
    );
    return OcrOutput(
      text: result.text,
      backendKind: kind,
      latencyMs: result.totalMs,
      page: request.page,
      avgConfidence: result.avgLineConfidence,
    );
  }

  @override
  Future<void> dispose() async {
    await _owned?.dispose();
    _owned = null;
  }
}

/// Adaptador nativo de [AsrBackend] sobre `sherpa_onnx` Whisper int8.
class NativeLocalAsrBackend implements AsrBackend {
  const NativeLocalAsrBackend({this.model = LocalWhisperModel.small});

  final LocalWhisperModel model;

  @override
  AiBackendKind get kind => AiBackendKind.localOnDevice;

  @override
  bool get requiresNetwork => false;

  @override
  Future<bool> isAvailable() => LocalAsrService.isDownloaded(model);

  @override
  Future<AsrOutput> transcribe(AsrRequest request) async {
    final path = request.filePath;
    if (path == null || path.isEmpty) {
      throw const AiBackendException(
        'NativeLocalAsrBackend requiere filePath local.',
        code: 'missing_file_path',
      );
    }
    final tr = await LocalAsrService.transcribeFile(
      path,
      model: model,
      language: request.language,
    );
    return AsrOutput(
      text: tr.text,
      backendKind: kind,
      latencyMs: tr.latencyMs,
      durationSeconds: tr.durationSeconds,
    );
  }

  @override
  Future<void> dispose() async {}
}

CapabilityRegistry createCapabilityRegistry({AiTelemetrySink? onTelemetry}) =>
    CapabilityRegistry(
      platformName: 'native',
      capabilities: PlatformCapabilities.native,
      ocrBackends: [NativeLocalOcrBackend()],
      asrBackends: const [NativeLocalAsrBackend()],
      fieldMapBackends: const [HeuristicFieldMapBackend()],
      ragBackends: const <RagBackend>[],
      onTelemetry: onTelemetry,
    );
