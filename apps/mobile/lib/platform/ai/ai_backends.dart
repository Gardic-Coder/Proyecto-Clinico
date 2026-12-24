import 'dart:typed_data';

export '../../ai/field_mapping.dart'
    show
        FieldMapBackend,
        FieldMapCapability,
        FieldMapRequest,
        FieldMapResult,
        FieldMapSuggestion,
        HeuristicFieldMapBackend;

/// Categoría abstracta del backend de IA sin exponer IDs de modelos ni
/// proveedores a la UI (#268 — Parte 4 de #248).
enum AiBackendKind {
  localOnDevice('local_on_device'),
  localDlc('local_dlc'),
  heuristic('heuristic'),
  server('server'),
  unavailable('unavailable');

  const AiBackendKind(this.wireName);

  final String wireName;

  bool get isLocalModel =>
      this == AiBackendKind.localOnDevice || this == AiBackendKind.localDlc;
}

/// Evento de telemetría estrictamente PII-free (ADR 0007 / #268).
///
/// Registra únicamente operación, categoría de backend, plataforma, latencia y
/// si ocurrió fallback; jamás incluye texto clínico, nombres ni IDs de modelos.
class AiExecutionTelemetry {
  const AiExecutionTelemetry({
    required this.operation,
    required this.backendKind,
    required this.platform,
    required this.latencyMs,
    required this.succeeded,
    this.usedFallback = false,
    this.errorCode,
  });

  final String operation;
  final AiBackendKind backendKind;
  final String platform;
  final int latencyMs;
  final bool succeeded;
  final bool usedFallback;
  final String? errorCode;

  Map<String, Object?> toJson() => <String, Object?>{
        'operation': operation,
        'backend_kind': backendKind.wireName,
        'platform': platform,
        'latency_ms': latencyMs,
        'succeeded': succeeded,
        'used_fallback': usedFallback,
        if (errorCode != null) 'error_code': errorCode,
      };
}

typedef AiTelemetrySink = void Function(AiExecutionTelemetry event);

/// Excepción neutral de plataforma cuando ningún backend pudo completar una
/// tarea de IA.
class AiBackendException implements Exception {
  const AiBackendException(
    this.message, {
    required this.code,
    this.cause,
  });

  final String message;
  final String code;
  final Object? cause;

  @override
  String toString() => message;
}

class OcrRequest {
  const OcrRequest({
    this.filePath,
    this.bytes,
    this.page = 0,
    this.enhanceContrast = false,
  });

  final String? filePath;
  final Uint8List? bytes;
  final int page;
  final bool enhanceContrast;
}

class OcrOutput {
  const OcrOutput({
    required this.text,
    required this.backendKind,
    required this.latencyMs,
    this.page = 0,
    this.avgConfidence,
  });

  final String text;
  final AiBackendKind backendKind;
  final int latencyMs;
  final int page;
  final double? avgConfidence;
}

/// Contrato neutral de OCR por plataforma (#268).
abstract interface class OcrBackend {
  AiBackendKind get kind;

  bool get requiresNetwork;

  Future<bool> isAvailable();

  Future<OcrOutput> recognize(OcrRequest request);

  Future<void> dispose();
}

class AsrRequest {
  const AsrRequest({
    this.filePath,
    this.bytes,
    this.mimeType = 'audio/wav',
    this.language = 'es',
  });

  final String? filePath;
  final Uint8List? bytes;
  final String mimeType;
  final String language;
}

class AsrOutput {
  const AsrOutput({
    required this.text,
    required this.backendKind,
    required this.latencyMs,
    this.durationSeconds = 0,
  });

  final String text;
  final AiBackendKind backendKind;
  final int latencyMs;
  final double durationSeconds;
}

/// Contrato neutral de transcripción de audio (ASR) por plataforma (#268).
abstract interface class AsrBackend {
  AiBackendKind get kind;

  bool get requiresNetwork;

  Future<bool> isAvailable();

  Future<AsrOutput> transcribe(AsrRequest request);

  Future<void> dispose();
}

class RagQueryRequest {
  const RagQueryRequest({
    required this.pseudonymizedQuery,
    this.topK = 5,
    this.minConfidence = 0.55,
  });

  /// Consulta ya seudonimizada por el filtro PII local (#210).
  final String pseudonymizedQuery;
  final int topK;
  final double minConfidence;
}

class RagSnippet {
  const RagSnippet({
    required this.sourceTitle,
    required this.excerpt,
    required this.score,
    this.page,
  });

  final String sourceTitle;
  final String excerpt;
  final double score;
  final int? page;
}

class RagQueryOutput {
  const RagQueryOutput({
    required this.snippets,
    required this.backendKind,
    required this.latencyMs,
    this.abstained = false,
    this.abstentionReason,
  });

  final List<RagSnippet> snippets;
  final AiBackendKind backendKind;
  final int latencyMs;
  final bool abstained;
  final String? abstentionReason;
}

/// Contrato neutral de consulta RAG clínica por plataforma (#268).
abstract interface class RagBackend {
  AiBackendKind get kind;

  bool get requiresNetwork;

  Future<bool> isAvailable();

  Future<RagQueryOutput> query(RagQueryRequest request);

  Future<void> dispose();
}
