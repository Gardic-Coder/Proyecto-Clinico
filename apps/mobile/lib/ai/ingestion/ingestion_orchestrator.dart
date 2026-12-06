import '../../patients/models/patient.dart';
import '../field_mapping.dart';
import '../pii_filter.dart';
import '../../templates/models/note_fragment.dart';
import 'ingestion_models.dart';

/// Orquestador único de ingesta: fuente → bloques → fragmentos → mapping.
///
/// Garantías:
/// - todos los extractores devuelven [ExtractedSource] y terminan en el mismo
///   contrato de [NoteFragment];
/// - los IDs de fragmento son deterministas por `jobId`, así que cancelar y
///   reintentar no duplica;
/// - el filtro PII se ejecuta **una sola vez** y el texto original nunca se
///   incluye en telemetría;
/// - los fragmentos locales conservan el texto clínico; [IngestionResult.egress]
///   es lo único que debe enviarse a RAG o a un backend remoto.
class IngestionOrchestrator {
  IngestionOrchestrator({
    required List<IngestionExtractor> extractors,
    this.policy = const IngestionPolicy(),
    PiiRedactCallback? redact,
    FieldMapBackend? fieldMapBackend,
  })  : _extractors = List<IngestionExtractor>.unmodifiable(extractors),
        _redact = redact ?? _defaultRedact,
        _fieldMapBackend =
            fieldMapBackend ?? const HeuristicFieldMapBackend();

  final List<IngestionExtractor> _extractors;
  final IngestionPolicy policy;
  final PiiRedactCallback _redact;
  final FieldMapBackend _fieldMapBackend;

  static PiiRedaction _defaultRedact(String text, {Patient? patient}) {
    return PiiFilter().redact(text, patient: patient);
  }

  Future<IngestionResult> run(
    IngestionRequest request, {
    IngestionProgressCallback? onProgress,
  }) async {
    final watch = Stopwatch()..start();
    var attempts = 0;
    var usedServer = false;
    String? selectedBackend;

    if (request.cancelled) {
      return _terminal(
        request: request,
        status: IngestionStatus.cancelled,
        watch: watch,
        attempts: attempts,
        backendId: 'none',
        usedServer: false,
      );
    }

    final selected = _select(request);
    if (selected == null) {
      return _terminal(
        request: request,
        status: IngestionStatus.failed,
        watch: watch,
        attempts: attempts,
        backendId: 'none',
        usedServer: false,
        errorCode: 'backend_unavailable',
        errorMessage:
            'No hay extractor disponible para ${request.source.wireName}.',
      );
    }

    selectedBackend = selected.extractor.id;
    usedServer = selected.capability.isServer;

    if (selected.capability.isServer) {
      if (policy.requireConsentForServerMedia &&
          !request.consentToServerMedia) {
        return _terminal(
          request: request,
          status: IngestionStatus.failed,
          watch: watch,
          attempts: attempts,
          backendId: selectedBackend,
          usedServer: true,
          errorCode: 'consent_required',
          errorMessage:
              'La media al servidor requiere consentimiento explícito.',
        );
      }
      if (request.serverTtl == null) {
        return _terminal(
          request: request,
          status: IngestionStatus.failed,
          watch: watch,
          attempts: attempts,
          backendId: selectedBackend,
          usedServer: true,
          errorCode: 'ttl_required',
          errorMessage: 'La media al servidor requiere un TTL explícito.',
        );
      }
    }

    ExtractedSource? extracted;
    IngestionException? failure;
    while (attempts < policy.maxAttempts) {
      if (request.cancelled) {
        return _terminal(
          request: request,
          status: IngestionStatus.cancelled,
          watch: watch,
          attempts: attempts,
          backendId: selectedBackend,
          usedServer: usedServer,
        );
      }
      attempts++;
      try {
        extracted = await selected.extractor.extract(
          request,
          onProgress: onProgress ?? (_) {},
          isCancelled: () => request.cancelled,
        );
        break;
      } on IngestionCancelled {
        return _terminal(
          request: request,
          status: IngestionStatus.cancelled,
          watch: watch,
          attempts: attempts,
          backendId: selectedBackend,
          usedServer: usedServer,
        );
      } on IngestionException catch (e) {
        failure = e;
        if (!e.retryable || attempts >= policy.maxAttempts) break;
      } catch (e) {
        failure = IngestionException(
          'extractor_failed',
          'El extractor falló: $e',
        );
        break;
      }
    }

    if (extracted == null) {
      return _terminal(
        request: request,
        status: IngestionStatus.failed,
        watch: watch,
        attempts: attempts,
        backendId: selectedBackend,
        usedServer: usedServer,
        errorCode: failure?.code ?? 'extractor_failed',
        errorMessage: failure?.message ?? 'No se pudo extraer el contenido.',
      );
    }

    if (request.cancelled) {
      return _terminal(
        request: request,
        status: IngestionStatus.cancelled,
        watch: watch,
        attempts: attempts,
        backendId: selectedBackend,
        usedServer: usedServer,
      );
    }

    onProgress?.call(
      IngestionProgress(
        stage: IngestionStage.normalizing,
        completed: 0,
        total: extracted.blocks.length,
      ),
    );
    final fragments = _toFragments(request, extracted.blocks);
    if (fragments.isEmpty) {
      return _terminal(
        request: request,
        status: IngestionStatus.failed,
        watch: watch,
        attempts: attempts,
        backendId: selectedBackend,
        usedServer: usedServer,
        errorCode: 'empty_result',
        errorMessage: 'La fuente no produjo fragmentos.',
      );
    }
    onProgress?.call(
      IngestionProgress(
        stage: IngestionStage.normalizing,
        completed: fragments.length,
        total: fragments.length,
      ),
    );

    if (request.cancelled) {
      return _terminal(
        request: request,
        status: IngestionStatus.cancelled,
        watch: watch,
        attempts: attempts,
        backendId: selectedBackend,
        usedServer: usedServer,
      );
    }

    onProgress?.call(
      const IngestionProgress(
        stage: IngestionStage.filtering,
        completed: 0,
        total: 1,
      ),
    );
    final joined = fragments.map((f) => f.text).join('\n');
    IngestionEgress egress;
    try {
      final redaction = _redact(joined, patient: request.patient);
      egress = IngestionEgress(
        text: redaction.text,
        mapping: redaction.mapping,
        entities: redaction.entities,
      );
    } catch (e) {
      return _terminal(
        request: request,
        status: IngestionStatus.failed,
        watch: watch,
        attempts: attempts,
        backendId: selectedBackend,
        usedServer: usedServer,
        errorCode: 'pii_failed',
        errorMessage: 'El filtro PII falló; se bloquea el egress.',
      );
    }
    onProgress?.call(
      const IngestionProgress(
        stage: IngestionStage.filtering,
        completed: 1,
        total: 1,
      ),
    );

    FieldMapResult? fieldMap;
    if (request.template != null) {
      onProgress?.call(
        const IngestionProgress(
          stage: IngestionStage.mapping,
          completed: 0,
          total: 1,
        ),
      );
      fieldMap = await _fieldMapBackend.map(
        FieldMapRequest(
          fragments: fragments,
          template: request.template!,
          patientId: request.patient?.id,
        ),
      );
      onProgress?.call(
        const IngestionProgress(
          stage: IngestionStage.mapping,
          completed: 1,
          total: 1,
        ),
      );
    }

    onProgress?.call(
      IngestionProgress(
        stage: IngestionStage.done,
        completed: fragments.length,
        total: fragments.length,
      ),
    );
    watch.stop();
    return IngestionResult(
      request: request,
      status: IngestionStatus.done,
      fragments: fragments,
      egress: egress,
      fieldMap: fieldMap,
      telemetry: IngestionTelemetry(
        jobId: request.jobId,
        source: request.source,
        status: IngestionStatus.done,
        backendId: selectedBackend,
        attempts: attempts,
        fragmentCount: fragments.length,
        redactionCount: egress.entityCount,
        durationMs: watch.elapsedMilliseconds,
        usedServer: usedServer,
        pageCount: extracted.pageCount,
      ),
    );
  }

  _SelectedExtractor? _select(IngestionRequest request) {
    final candidates = _extractors
        .where((e) => e.sources.contains(request.source))
        .toList(growable: false);
    // Dictado nativo ya llega como texto: no hay que enviar nada al servidor.
    if (request.source == IngestionSource.dictation &&
        (request.audioPath ?? '').trim().isEmpty &&
        (request.text ?? '').trim().isNotEmpty) {
      for (final extractor in candidates) {
        if (extractor.capabilities.contains(IngestionCapability.manual)) {
          return _SelectedExtractor(
            extractor,
            IngestionCapability.manual,
          );
        }
      }
    }
    // Preferencia local → servidor → manual; el orden de registro desempata.
    const preference = [
      IngestionCapability.localOcr,
      IngestionCapability.localAsr,
      IngestionCapability.documentLocal,
      IngestionCapability.serverOcr,
      IngestionCapability.serverAsr,
      IngestionCapability.documentServer,
      IngestionCapability.manual,
    ];

    for (final capability in preference) {
      if (!policy.allows(capability)) continue;
      for (final extractor in candidates) {
        if (extractor.capabilities.contains(capability)) {
          return _SelectedExtractor(extractor, capability);
        }
      }
    }
    return null;
  }

  List<NoteFragment> _toFragments(
    IngestionRequest request,
    List<ExtractedBlock> blocks,
  ) {
    final now = DateTime.now().toUtc();
    final noteId = request.noteId ?? request.jobId;
    final out = <NoteFragment>[];
    final buffer = StringBuffer();
    var order = 0;

    for (final block in blocks) {
      final text = block.text.trim();
      if (text.isEmpty) continue;
      if (order > 0) buffer.write('\n');
      final start = buffer.length;
      buffer.write(text);
      final end = buffer.length;
      out.add(
        NoteFragment(
          id: '${request.jobId}-frag-${order.toString().padLeft(4, '0')}',
          noteId: noteId,
          text: text,
          startOffset: start,
          endOffset: end,
          source: block.source ?? _sourceFor(request.source),
          confidence: block.confidence,
          bbox: block.bbox,
          page: block.page < 1 ? 1 : block.page,
          orderIndex: order,
          revision: 1,
          createdAt: now,
          updatedAt: now,
        ),
      );
      order++;
    }
    return out;
  }

  static NoteFragmentSource _sourceFor(IngestionSource source) {
    return switch (source) {
      IngestionSource.camera || IngestionSource.pageTrain =>
        NoteFragmentSource.ocr,
      IngestionSource.dictation => NoteFragmentSource.asr,
      IngestionSource.document => NoteFragmentSource.pdfImport,
      IngestionSource.manual => NoteFragmentSource.manual,
    };
  }

  IngestionResult _terminal({
    required IngestionRequest request,
    required IngestionStatus status,
    required Stopwatch watch,
    required int attempts,
    required String backendId,
    required bool usedServer,
    String? errorCode,
    String? errorMessage,
  }) {
    watch.stop();
    return IngestionResult(
      request: request,
      status: status,
      fragments: const [],
      errorCode: errorCode,
      errorMessage: errorMessage,
      telemetry: IngestionTelemetry(
        jobId: request.jobId,
        source: request.source,
        status: status,
        backendId: backendId,
        attempts: attempts,
        fragmentCount: 0,
        redactionCount: 0,
        durationMs: watch.elapsedMilliseconds,
        usedServer: usedServer,
        errorCode: errorCode,
      ),
    );
  }
}

class _SelectedExtractor {
  const _SelectedExtractor(this.extractor, this.capability);

  final IngestionExtractor extractor;
  final IngestionCapability capability;
}
