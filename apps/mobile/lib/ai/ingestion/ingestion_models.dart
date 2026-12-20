import 'dart:typed_data';

import '../../geometry/normalized_bbox.dart';
import '../../patients/models/patient.dart';
import '../../templates/models/note_fragment.dart';
import '../../templates/models/template_models.dart';
import '../field_mapping.dart';
import '../pii_filter.dart';

/// Fuente de ingesta unificada.
enum IngestionSource {
  camera('camera'),
  pageTrain('page_train'),
  dictation('dictation'),
  document('document'),
  manual('manual');

  const IngestionSource(this.wireName);

  final String wireName;
}

/// Capacidad que aporta un extractor de ingesta.
enum IngestionCapability {
  localOcr,
  serverOcr,
  localAsr,
  serverAsr,
  documentLocal,
  documentServer,
  manual;

  bool get isServer => switch (this) {
        serverOcr || serverAsr || documentServer => true,
        _ => false,
      };
}

/// Estado del pipeline de ingesta.
enum IngestionStatus { done, cancelled, failed }

/// Etapas visibles para progreso y telemetría PII-free.
enum IngestionStage {
  extracting,
  normalizing,
  filtering,
  mapping,
  done;

  String get wireName => name;
}

/// Bloque de texto extraído de cualquier fuente.
class ExtractedBlock {
  const ExtractedBlock({
    required this.text,
    this.page = 0,
    this.bbox,
    this.confidence,
    this.source,
  });

  final String text;
  final int page;
  final NormalizedBBox? bbox;
  final double? confidence;

  /// Override de procedencia (p. ej. PDF vs DOCX). Si es null se deriva de la
  /// fuente de ingesta.
  final NoteFragmentSource? source;

  ExtractedBlock copyWith({String? text, int? page}) => ExtractedBlock(
        text: text ?? this.text,
        page: page ?? this.page,
        bbox: bbox,
        confidence: confidence,
        source: source,
      );
}

/// Salida normalizada de un extractor, sin decisión sobre fragmentos ni PII.
class ExtractedSource {
  const ExtractedSource({
    required this.blocks,
    required this.backendId,
    this.pageCount = 1,
    this.engine,
  });

  final List<ExtractedBlock> blocks;
  final String backendId;
  final int pageCount;
  final String? engine;
}

/// Progreso del pipeline. `completed`/`total` son páginas o bloques, no texto.
class IngestionProgress {
  const IngestionProgress({
    required this.stage,
    required this.completed,
    required this.total,
  });

  final IngestionStage stage;
  final int completed;
  final int total;

  double get fraction => total <= 0 ? 0 : (completed / total).clamp(0.0, 1.0);
}

/// Estado de salida para RAG y cualquier llamada remota.
///
/// `mapping` vive solo en RAM y nunca se incluye en telemetría.
class IngestionEgress {
  const IngestionEgress({
    required this.text,
    required this.mapping,
    required this.entities,
  });

  final String text;
  final Map<String, String> mapping;
  final List<PiiEntityCount> entities;

  int get entityCount => entities.fold(0, (sum, e) => sum + e.count);
}

/// Solicitud de ingesta multi-fuente.
class IngestionRequest {
  const IngestionRequest({
    required this.jobId,
    required this.source,
    this.noteId,
    this.text,
    this.imagePaths = const [],
    this.audioPath,
    this.fileName,
    this.documentBytes,
    this.template,
    this.patient,
    this.isCancelled,
    this.consentToServerMedia = false,
    this.serverTtl,
  });

  /// Identificador estable para reintentos e idempotencia.
  final String jobId;

  final IngestionSource source;
  final String? noteId;

  /// Texto manual o dictado nativo.
  final String? text;

  /// Fotos del tren o cámara, en orden.
  final List<String> imagePaths;

  /// Audio para ASR local o servidor.
  final String? audioPath;

  final String? fileName;
  final Uint8List? documentBytes;

  final TemplateVersion? template;
  final Patient? patient;
  final bool Function()? isCancelled;

  /// Consentimiento explícito para enviar media al servidor.
  final bool consentToServerMedia;

  /// TTL solicitado para media en servidor.
  final Duration? serverTtl;

  bool get cancelled => isCancelled?.call() ?? false;

  bool get isMediaSource =>
      source == IngestionSource.camera ||
      source == IngestionSource.pageTrain ||
      (source == IngestionSource.dictation && audioPath != null);
}

/// Telemetría PII-free: solo códigos, contadores y duraciones.
class IngestionTelemetry {
  const IngestionTelemetry({
    required this.jobId,
    required this.source,
    required this.status,
    required this.backendId,
    required this.attempts,
    required this.fragmentCount,
    required this.redactionCount,
    required this.durationMs,
    required this.usedServer,
    this.pageCount = 0,
    this.errorCode,
  });

  final String jobId;
  final IngestionSource source;
  final IngestionStatus status;
  final String backendId;
  final int attempts;
  final int fragmentCount;
  final int redactionCount;
  final int durationMs;
  final bool usedServer;
  final int pageCount;
  final String? errorCode;

  Map<String, Object?> toJson() => {
        'job_id': jobId,
        'source': source.wireName,
        'status': status.name,
        'backend_id': backendId,
        'attempts': attempts,
        'fragment_count': fragmentCount,
        'redaction_count': redactionCount,
        'duration_ms': durationMs,
        'used_server': usedServer,
        'page_count': pageCount,
        if (errorCode != null) 'error_code': errorCode,
      };
}

/// Resultado del pipeline. Los fragmentos conservan el texto clínico local; el
/// egress redactado es lo único que puede viajar a RAG o a un backend servidor.
class IngestionResult {
  const IngestionResult({
    required this.request,
    required this.status,
    required this.fragments,
    required this.telemetry,
    this.egress,
    this.fieldMap,
    this.errorCode,
    this.errorMessage,
  });

  final IngestionRequest request;
  final IngestionStatus status;
  final List<NoteFragment> fragments;
  final IngestionTelemetry telemetry;
  final IngestionEgress? egress;
  final FieldMapResult? fieldMap;
  final String? errorCode;
  final String? errorMessage;

  bool get isDone => status == IngestionStatus.done;
}

/// Error de ingesta con código estable y política de reintento.
class IngestionException implements Exception {
  const IngestionException(
    this.code,
    this.message, {
    this.retryable = false,
  });

  final String code;
  final String message;
  final bool retryable;

  @override
  String toString() => 'IngestionException($code): $message';
}

/// Cancelación solicitada por el usuario.
class IngestionCancelled implements Exception {
  const IngestionCancelled();
}

/// Política de selección por capacidad y plataforma.
class IngestionPolicy {
  const IngestionPolicy({
    this.allowLocalMedia = true,
    this.allowServerMedia = true,
    this.requireConsentForServerMedia = true,
    this.maxAttempts = 2,
  });

  /// En PWA se usa `false`: no se intentan cargar modelos locales.
  final bool allowLocalMedia;

  /// El servidor OCR/ASR solo se usa si está habilitado.
  final bool allowServerMedia;

  final bool requireConsentForServerMedia;
  final int maxAttempts;

  bool allows(IngestionCapability capability) {
    if (capability.isServer) return allowServerMedia;
    if (capability == IngestionCapability.manual) return true;
    return allowLocalMedia;
  }

  /// Perfil por plataforma: PWA nunca intenta cargar modelos locales.
  static IngestionPolicy forPlatform({required bool isWeb}) {
    if (isWeb) {
      return const IngestionPolicy(
        allowLocalMedia: false,
        allowServerMedia: true,
      );
    }
    return const IngestionPolicy();
  }
}

typedef IngestionProgressCallback = void Function(IngestionProgress progress);

/// Contrato de un extractor por fuente.
abstract class IngestionExtractor {
  String get id;

  Set<IngestionSource> get sources;

  Set<IngestionCapability> get capabilities;

  Future<ExtractedSource> extract(
    IngestionRequest request, {
    required IngestionProgressCallback onProgress,
    required bool Function() isCancelled,
  });
}

/// Redactor inyectable para verificar que el PII se aplica una sola vez.
typedef PiiRedactCallback = PiiRedaction Function(
  String text, {
  Patient? patient,
});
