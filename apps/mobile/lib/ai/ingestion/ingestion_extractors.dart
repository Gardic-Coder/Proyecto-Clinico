import '../../templates/models/note_fragment.dart';
import '../field_mapping.dart';
import '../../features/import/document_import_models.dart';
import '../../features/import/document_importer.dart';
import 'ingestion_models.dart';

/// Extractor de texto manual o dictado nativo.
class ManualIngestionExtractor implements IngestionExtractor {
  const ManualIngestionExtractor();

  @override
  String get id => 'manual-v1';

  @override
  Set<IngestionSource> get sources => const {
        IngestionSource.manual,
        IngestionSource.dictation,
      };

  @override
  Set<IngestionCapability> get capabilities => const {IngestionCapability.manual};

  @override
  Future<ExtractedSource> extract(
    IngestionRequest request, {
    required IngestionProgressCallback onProgress,
    required bool Function() isCancelled,
  }) async {
    final text = request.text ?? '';
    if (text.trim().isEmpty) {
      throw const IngestionException(
        'empty_text',
        'No hay texto para procesar.',
      );
    }
    if (isCancelled()) throw const IngestionCancelled();
    final blocks = <ExtractedBlock>[];
    for (final line in text.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      blocks.add(ExtractedBlock(text: trimmed));
    }
    onProgress(
      IngestionProgress(
        stage: IngestionStage.extracting,
        completed: blocks.length,
        total: blocks.length,
      ),
    );
    return ExtractedSource(
      blocks: blocks,
      backendId: id,
      pageCount: 1,
      engine: 'manual',
    );
  }
}

/// Extractor OCR inyectable. El callback puede usar ML Kit local o el servidor
/// OCR; la política decide qué instancia se registra.
class OcrIngestionExtractor implements IngestionExtractor {
  const OcrIngestionExtractor({
    required this.id,
    required this.capability,
    required this.recognize,
    this.sources = const {
      IngestionSource.camera,
      IngestionSource.pageTrain,
    },
  });

  @override
  final String id;

  final IngestionCapability capability;

  @override
  final Set<IngestionSource> sources;

  final Future<ExtractedSource> Function(
    IngestionRequest request, {
    required IngestionProgressCallback onProgress,
    required bool Function() isCancelled,
  }) recognize;

  @override
  Set<IngestionCapability> get capabilities => {capability};

  @override
  Future<ExtractedSource> extract(
    IngestionRequest request, {
    required IngestionProgressCallback onProgress,
    required bool Function() isCancelled,
  }) {
    if (request.imagePaths.isEmpty) {
      throw const IngestionException(
        'no_images',
        'No hay imágenes para procesar.',
      );
    }
    return recognize(
      request,
      onProgress: onProgress,
      isCancelled: isCancelled,
    );
  }
}

/// Extractor ASR inyectable. Acepta dictado nativo (`request.text`) o audio
/// (`request.audioPath`); el callback decide el motor local o servidor.
class AsrIngestionExtractor implements IngestionExtractor {
  const AsrIngestionExtractor({
    required this.id,
    required this.capability,
    required this.transcribe,
    this.sources = const {IngestionSource.dictation},
  });

  @override
  final String id;

  final IngestionCapability capability;

  @override
  final Set<IngestionSource> sources;

  final Future<ExtractedSource> Function(
    IngestionRequest request, {
    required IngestionProgressCallback onProgress,
    required bool Function() isCancelled,
  }) transcribe;

  @override
  Set<IngestionCapability> get capabilities => {capability};

  @override
  Future<ExtractedSource> extract(
    IngestionRequest request, {
    required IngestionProgressCallback onProgress,
    required bool Function() isCancelled,
  }) {
    if ((request.text ?? '').trim().isEmpty &&
        (request.audioPath ?? '').trim().isEmpty) {
      throw const IngestionException(
        'no_audio',
        'No hay audio ni texto dictado para procesar.',
      );
    }
    return transcribe(
      request,
      onProgress: onProgress,
      isCancelled: isCancelled,
    );
  }
}

/// Extractor de documentos `.docx`/`.pdf` usando el importador de #212.
///
/// El importador puede usar OCR local o servidor según la instancia inyectada;
/// la capacidad declarada debe reflejarlo.
class DocumentIngestionExtractor implements IngestionExtractor {
  DocumentIngestionExtractor({
    required this.importer,
    this.capability = IngestionCapability.documentLocal,
  });

  final DocumentImporter importer;
  final IngestionCapability capability;

  @override
  String get id => 'document-v1';

  @override
  Set<IngestionSource> get sources => const {IngestionSource.document};

  @override
  Set<IngestionCapability> get capabilities => {capability};

  @override
  Future<ExtractedSource> extract(
    IngestionRequest request, {
    required IngestionProgressCallback onProgress,
    required bool Function() isCancelled,
  }) async {
    final fileName = request.fileName;
    final bytes = request.documentBytes;
    if (fileName == null || fileName.trim().isEmpty || bytes == null) {
      throw const IngestionException(
        'no_document',
        'No hay documento para procesar.',
      );
    }

    try {
      final document = await importer.importDocument(
        fileName: fileName,
        bytes: bytes,
        isCancelled: isCancelled,
        onProgress: (completed, total) {
          onProgress(
            IngestionProgress(
              stage: IngestionStage.extracting,
              completed: completed,
              total: total,
            ),
          );
        },
      );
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
              page: page.page,
              source: fragmentSource,
            ),
          );
        }
      }
      if (blocks.isEmpty) {
        throw DocumentImportException.emptyDocument;
      }
      return ExtractedSource(
        blocks: blocks,
        backendId: id,
        pageCount: document.pageCount,
        engine: document.usedOcr ? 'document_ocr' : 'document_text',
      );
    } on DocumentImportCancelled {
      throw const IngestionCancelled();
    } on DocumentImportException catch (e) {
      throw IngestionException(
        e.code,
        e.message,
        retryable: e.code == 'ocr_failed' || e.code == 'pdf_engine_unavailable',
      );
    }
  }
}

/// Adaptador de comodidad para integrar el mapeo heurístico (#29).
const FieldMapBackend _defaultFieldMapBackend = HeuristicFieldMapBackend();

/// Expuesto para que el orquestador no dependa de la implementación concreta.
FieldMapBackend get defaultIngestionFieldMapBackend => _defaultFieldMapBackend;
