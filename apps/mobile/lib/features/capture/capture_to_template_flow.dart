import '../../ai/field_mapping.dart';
import '../../ai/ingestion/ingestion_extractors.dart';
import '../../ai/ingestion/ingestion_models.dart';
import '../../ai/ingestion/ingestion_orchestrator.dart';
import '../../patients/models/patient.dart';
import '../../storage/uuid_v7.dart';
import '../../templates/models/note_fragment.dart';
import '../../templates/models/template_models.dart';
import '../import/document_import_models.dart';
import 'page_train/page_train_models.dart';

/// Coordinador unificado que conecta captura multipágina, importación PDF/DOCX
/// y dictado/texto con [IngestionOrchestrator] (#213) para poblar la libreta
/// inteligente y la plantilla clínica (#31).
///
/// Garantías:
/// - todas las fuentes pasan por el mismo orquestador (normalización, filtro
///   PII en una sola pasada y mapeo heurístico/semántico);
/// - el `jobId` es estable entre reintentos para no duplicar fragmentos;
/// - cancelar nunca muta la nota ni deja fragmentos parciales.
class CaptureToTemplateCoordinator {
  const CaptureToTemplateCoordinator({
    this.fieldMapBackend = const HeuristicFieldMapBackend(),
  });

  final FieldMapBackend fieldMapBackend;

  /// Ejecuta el pipeline unificado a partir de un [PageTrainResult] ya
  /// capturado con OCR on-device (#211).
  Future<IngestionResult> runFromPageTrainResult({
    required PageTrainResult result,
    required TemplateVersion template,
    required String noteId,
    String? jobId,
    Patient? patient,
    bool Function()? isCancelled,
    IngestionProgressCallback? onProgress,
  }) async {
    final resolvedJobId = jobId ?? UuidV7.generate();
    final blocks = <ExtractedBlock>[];
    for (final page in result.pages) {
      if (page.fragments.isNotEmpty) {
        for (final fragment in page.fragments) {
          final text = fragment.text.trim();
          if (text.isEmpty) continue;
          blocks.add(
            ExtractedBlock(
              text: text,
              page: fragment.page < 1 ? 1 : fragment.page,
              bbox: fragment.bbox,
              confidence: fragment.confidence,
              source: NoteFragmentSource.ocr,
            ),
          );
        }
      } else {
        for (final line in page.text.split('\n')) {
          final trimmed = line.trim();
          if (trimmed.isEmpty) continue;
          blocks.add(
            ExtractedBlock(
              text: trimmed,
              page: page.page < 1 ? 1 : page.page,
              confidence: page.avgConfidence,
              source: NoteFragmentSource.ocr,
            ),
          );
        }
      }
    }

    final extractor = OcrIngestionExtractor(
      id: 'page-train-local-ocr-v1',
      capability: IngestionCapability.localOcr,
      recognize: (request, {required onProgress, required isCancelled}) async {
        if (isCancelled()) throw const IngestionCancelled();
        if (blocks.isEmpty) {
          throw const IngestionException(
            'empty_ocr',
            'No se detectó texto legible en las fotos.',
          );
        }
        onProgress(
          IngestionProgress(
            stage: IngestionStage.extracting,
            completed: result.pages.length,
            total: result.pages.length,
          ),
        );
        return ExtractedSource(
          blocks: blocks,
          backendId: 'page-train-local-ocr-v1',
          pageCount: result.pages.length,
          engine: 'mlkit_local',
        );
      },
    );

    final orchestrator = IngestionOrchestrator(
      extractors: [extractor],
      fieldMapBackend: fieldMapBackend,
    );

    return orchestrator.run(
      IngestionRequest(
        jobId: resolvedJobId,
        source: IngestionSource.pageTrain,
        noteId: noteId,
        // Ruta simbólica por página para satisfacer la precondición del extractor.
        imagePaths: [
          for (var i = 0; i < result.pages.length; i++) 'page-$i',
        ],
        template: template,
        patient: patient,
        isCancelled: isCancelled,
      ),
      onProgress: onProgress,
    );
  }

  /// Ejecuta el pipeline unificado a partir de un [ImportedDocument]
  /// extraído de `.pdf` o `.docx` (#212).
  Future<IngestionResult> runFromDocumentImport({
    required ImportedDocument document,
    required TemplateVersion template,
    required String noteId,
    String? jobId,
    Patient? patient,
    bool Function()? isCancelled,
    IngestionProgressCallback? onProgress,
  }) async {
    final resolvedJobId = jobId ?? UuidV7.generate();
    final fragmentSource = document.format == DocumentImportFormat.pdf
        ? NoteFragmentSource.pdfImport
        : NoteFragmentSource.docxImport;
    final blocks = <ExtractedBlock>[];
    for (final page in document.pages) {
      for (final line in page.text.split('\n')) {
        final trimmed = line.trim();
        if (trimmed.isEmpty) continue;
        blocks.add(
          ExtractedBlock(
            text: trimmed,
            page: page.pageNumber,
            source: fragmentSource,
          ),
        );
      }
    }

    final extractor = _PreExtractedDocumentExtractor(
      blocks: blocks,
      pageCount: document.pageCount,
      engine: document.usedOcr ? 'document_ocr' : 'document_text',
    );

    final orchestrator = IngestionOrchestrator(
      extractors: [extractor],
      fieldMapBackend: fieldMapBackend,
    );

    return orchestrator.run(
      IngestionRequest(
        jobId: resolvedJobId,
        source: IngestionSource.document,
        noteId: noteId,
        fileName: document.fileName,
        template: template,
        patient: patient,
        isCancelled: isCancelled,
      ),
      onProgress: onProgress,
    );
  }

  /// Ejecuta el pipeline unificado para texto libre o dictado nativo.
  Future<IngestionResult> runFromText({
    required String text,
    required TemplateVersion template,
    required String noteId,
    String? jobId,
    Patient? patient,
    IngestionSource source = IngestionSource.dictation,
    bool Function()? isCancelled,
    IngestionProgressCallback? onProgress,
  }) {
    final orchestrator = IngestionOrchestrator(
      extractors: const [ManualIngestionExtractor()],
      fieldMapBackend: fieldMapBackend,
    );
    return orchestrator.run(
      IngestionRequest(
        jobId: jobId ?? UuidV7.generate(),
        source: source,
        noteId: noteId,
        text: text,
        template: template,
        patient: patient,
        isCancelled: isCancelled,
      ),
      onProgress: onProgress,
    );
  }
}

class _PreExtractedDocumentExtractor implements IngestionExtractor {
  const _PreExtractedDocumentExtractor({
    required this.blocks,
    required this.pageCount,
    required this.engine,
  });

  final List<ExtractedBlock> blocks;
  final int pageCount;
  final String engine;

  @override
  String get id => 'document-preextracted-v1';

  @override
  Set<IngestionSource> get sources => const {IngestionSource.document};

  @override
  Set<IngestionCapability> get capabilities =>
      const {IngestionCapability.documentLocal};

  @override
  Future<ExtractedSource> extract(
    IngestionRequest request, {
    required IngestionProgressCallback onProgress,
    required bool Function() isCancelled,
  }) async {
    if (isCancelled()) throw const IngestionCancelled();
    if (blocks.isEmpty) {
      throw const IngestionException(
        'empty_document',
        'El documento no contiene texto legible.',
      );
    }
    onProgress(
      IngestionProgress(
        stage: IngestionStage.extracting,
        completed: pageCount,
        total: pageCount,
      ),
    );
    return ExtractedSource(
      blocks: blocks,
      backendId: id,
      pageCount: pageCount,
      engine: engine,
    );
  }
}
