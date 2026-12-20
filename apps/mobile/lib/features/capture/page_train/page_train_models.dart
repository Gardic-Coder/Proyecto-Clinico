import '../../../geometry/normalized_bbox.dart';
import '../../../storage/uuid_v7.dart';
import '../../../templates/models/note_fragment.dart';

/// Estado de una página dentro del tren multipágina.
enum PageTrainStatus {
  pending,
  processing,
  done,
  failed;

  String get label => switch (this) {
        PageTrainStatus.pending => 'Pendiente',
        PageTrainStatus.processing => 'Procesando',
        PageTrainStatus.done => 'Lista',
        PageTrainStatus.failed => 'Error',
      };
}

/// Foto que forma parte del tren antes de ser procesada.
///
/// [owned] indica que el archivo es una copia temporal creada por la captura y
/// puede borrarse al quitar la página o descartar el tren. Nunca se marca una
/// imagen original de la galería del usuario como propia.
class PageTrainPage {
  const PageTrainPage({
    required this.id,
    required this.path,
    required this.name,
    this.owned = true,
  });

  final String id;
  final String path;
  final String name;
  final bool owned;

  PageTrainPage copyWith({String? name}) => PageTrainPage(
        id: id,
        path: path,
        name: name ?? this.name,
        owned: owned,
      );
}

/// Línea o bloque reconocido en una página, con su bbox normalizado.
class PageOcrFragment {
  const PageOcrFragment({
    required this.text,
    required this.page,
    this.bbox,
    this.confidence,
  });

  final String text;
  final int page;
  final NormalizedBBox? bbox;
  final double? confidence;

  Map<String, dynamic> toJson() => {
        'text': text,
        'page': page,
        if (bbox != null) 'bbox': bbox!.toJson(),
        if (confidence != null) 'confidence': confidence,
      };
}

/// Resultado OCR de una página concreta.
class PageOcrPageResult {
  const PageOcrPageResult({
    required this.page,
    required this.name,
    required this.text,
    required this.fragments,
    required this.latencyMs,
    this.engine,
    this.avgConfidence,
  });

  /// Índice 0-based dentro del tren.
  final int page;
  final String name;
  final String text;
  final List<PageOcrFragment> fragments;
  final int latencyMs;
  final String? engine;
  final double? avgConfidence;

  int get pageNumber => page + 1;

  PageOcrPageResult withPage(int index) => PageOcrPageResult(
        page: index,
        name: name,
        text: text,
        fragments: [
          for (final fragment in fragments)
            PageOcrFragment(
              text: fragment.text,
              page: index,
              bbox: fragment.bbox,
              confidence: fragment.confidence,
            ),
        ],
        latencyMs: latencyMs,
        engine: engine,
        avgConfidence: avgConfidence,
      );

  Map<String, dynamic> toJson() => {
        'page': page,
        'page_number': pageNumber,
        'name': name,
        'text': text,
        'fragments': fragments.map((f) => f.toJson()).toList(growable: false),
        'latency_ms': latencyMs,
        if (engine != null) 'engine': engine,
        if (avgConfidence != null) 'avg_confidence': avgConfidence,
      };
}

/// Tren consolidado en orden de página.
class PageTrainResult {
  const PageTrainResult({
    required this.pages,
    required this.elapsedMs,
  });

  final List<PageOcrPageResult> pages;
  final int elapsedMs;

  /// Texto consolidado: una página tras otra, separadas por una línea en blanco.
  String get text => pages
      .map((p) => p.text.trim())
      .where((text) => text.isNotEmpty)
      .join('\n\n');

  List<PageOcrFragment> get fragments =>
      [for (final page in pages) ...page.fragments];

  int get fragmentCount => fragments.length;

  Map<String, dynamic> toJson() => {
        'pages': pages.map((p) => p.toJson()).toList(growable: false),
        'elapsed_ms': elapsedMs,
        'text': text,
      };

  /// Convierte las líneas OCR en fragmentos de libreta conservando página,
  /// bbox, confianza y orden global (#204).
  List<NoteFragment> toNoteFragments({
    required String noteId,
    DateTime? now,
  }) {
    final timestamp = now ?? DateTime.now();
    final out = <NoteFragment>[];
    var order = 0;
    for (final page in pages) {
      for (final fragment in page.fragments) {
        final text = fragment.text.trim();
        if (text.isEmpty) continue;
        out.add(
          NoteFragment(
            id: UuidV7.generate(),
            noteId: noteId,
            text: text,
            source: NoteFragmentSource.ocr,
            confidence: fragment.confidence,
            bbox: fragment.bbox,
            page: fragment.page,
            orderIndex: order++,
            revision: 1,
            createdAt: timestamp,
            updatedAt: timestamp,
          ),
        );
      }
    }
    return out;
  }
}

/// Elemento del tren con su estado y resultado.
class PageTrainItem {
  const PageTrainItem({
    required this.page,
    this.status = PageTrainStatus.pending,
    this.result,
    this.error,
    this.attempts = 0,
  });

  final PageTrainPage page;
  final PageTrainStatus status;
  final PageOcrPageResult? result;
  final String? error;
  final int attempts;

  bool get canRetry => status == PageTrainStatus.failed;

  PageTrainItem copyWith({
    PageTrainStatus? status,
    PageOcrPageResult? result,
    String? error,
    int? attempts,
    bool clearResult = false,
    bool clearError = false,
  }) =>
      PageTrainItem(
        page: page,
        status: status ?? this.status,
        result: clearResult ? null : (result ?? this.result),
        error: clearError ? null : (error ?? this.error),
        attempts: attempts ?? this.attempts,
      );
}

/// Motor de OCR por página. La implementación nativa usa ML Kit; la web podrá
/// inyectar el adaptador server-AI de #255 sin cambiar el controlador.
abstract class PageOcrRunner {
  Future<PageOcrPageResult> recognize(
    PageTrainPage page, {
    required int pageIndex,
  });

  Future<void> dispose() async {}
}
