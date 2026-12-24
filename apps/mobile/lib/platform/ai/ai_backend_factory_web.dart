import '../platform_capabilities.dart';
import 'ai_backends.dart';
import 'capability_registry.dart';

/// Construye el [CapabilityRegistry] para PWA/Web (#268).
///
/// Prohibido registrar o importar ML Kit, `sherpa_onnx`, ONNX ni `dart:io`:
/// la PWA solo opera con backends de servidor (inyectables en #234/#255) y el
/// fallback determinista heurístico.
CapabilityRegistry createCapabilityRegistry({AiTelemetrySink? onTelemetry}) =>
    CapabilityRegistry(
      platformName: 'web',
      capabilities: PlatformCapabilities.web,
      ocrBackends: const <OcrBackend>[],
      asrBackends: const <AsrBackend>[],
      fieldMapBackends: const [HeuristicFieldMapBackend()],
      ragBackends: const <RagBackend>[],
      onTelemetry: onTelemetry,
    );
