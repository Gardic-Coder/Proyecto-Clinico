// ignore_for_file: prefer_initializing_formals

import 'dart:io';

import '../../../ai/local_ocr_service.dart';
import 'page_train_models.dart';

/// Borra las copias temporales propiedad del tren.
class PageTrainFileStore {
  const PageTrainFileStore();

  Future<void> discard(PageTrainPage page) async {
    if (!page.owned) return;
    final file = File(page.path);
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {
      // Mejor esfuerzo: un temporal huérfano no debe romper la captura.
    }
  }
}

/// OCR local (ML Kit) por página para el tren multipágina.
///
/// Reutiliza un único [LocalOcrService] y no paraleliza: cada página se
/// preprocesa, se reconoce y se libera antes de empezar la siguiente.
class LocalPageOcrRunner implements PageOcrRunner {
  LocalPageOcrRunner({
    LocalOcrConfig config = const LocalOcrConfig(),
    LocalOcrService? service,
  })  : _config = config,
        _service = service ?? LocalOcrService();

  final LocalOcrConfig _config;
  final LocalOcrService _service;

  @override
  Future<PageOcrPageResult> recognize(
    PageTrainPage page, {
    required int pageIndex,
  }) async {
    final result = await _service.recognizeFile(
      File(page.path),
      config: _config,
      page: pageIndex,
    );

    final fragments = <PageOcrFragment>[];
    for (final block in result.blocks) {
      for (final line in block.lines) {
        final text = line.text.trim();
        if (text.isEmpty) continue;
        fragments.add(
          PageOcrFragment(
            text: text,
            page: pageIndex,
            bbox: line.bbox,
            confidence: line.confidence,
          ),
        );
      }
    }

    return PageOcrPageResult(
      page: pageIndex,
      name: page.name,
      text: result.text,
      fragments: fragments,
      latencyMs: result.totalMs,
      engine: result.engine,
      avgConfidence: result.avgLineConfidence,
    );
  }

  @override
  Future<void> dispose() => _service.dispose();
}
