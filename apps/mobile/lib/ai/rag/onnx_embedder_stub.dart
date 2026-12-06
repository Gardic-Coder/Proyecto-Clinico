import 'dart:typed_data';

import 'onnx_embedder.dart';

class _UnsupportedOnnxEmbeddingRunner implements OnnxEmbeddingRunner {
  @override
  bool get isSupported => false;

  @override
  bool get isLoaded => false;

  @override
  Future<void> load({
    required String modelPath,
    required String tokenizerPath,
    int intraOpThreads = 2,
    String? libraryPath,
  }) async {
    throw UnsupportedError(
      'Los embeddings ONNX locales no están disponibles en esta plataforma.',
    );
  }

  @override
  Future<List<Float32List>> embedTexts(
    List<String> texts, {
    int maxLength = 256,
  }) async {
    throw UnsupportedError(
      'Los embeddings ONNX locales no están disponibles en esta plataforma.',
    );
  }

  @override
  Future<void> dispose() async {}
}

OnnxEmbeddingRunner createPlatformOnnxEmbeddingRunner() =>
    _UnsupportedOnnxEmbeddingRunner();
