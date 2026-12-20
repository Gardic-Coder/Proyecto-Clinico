import 'dart:typed_data';

import 'onnx_embedder_stub.dart'
    if (dart.library.ffi) 'onnx_embedder_ffi.dart' as impl;

/// Contrato de ejecución local del modelo ONNX de embeddings (`e5-small`).
///
/// La implementación nativa usa `dart:ffi` contra `libonnxruntime.so` (ya
/// empaquetada por `sherpa_onnx` en Android/Linux/iOS) en un Isolate dedicado
/// para no bloquear el hilo de UI ni introducir colisiones de ABI. En Web/PWA
/// se usa un stub no soportado.
abstract class OnnxEmbeddingRunner {
  /// Indica si la plataforma actual soporta inferencia ONNX local.
  bool get isSupported;

  /// `true` cuando el modelo y el tokenizador están cargados en memoria.
  bool get isLoaded;

  /// Carga el archivo `.onnx` y el `tokenizer.json` en el worker dedicado.
  Future<void> load({
    required String modelPath,
    required String tokenizerPath,
    int intraOpThreads = 2,
    String? libraryPath,
  });

  /// Calcula embeddings L2-normalizados (384 dims) para [texts] ya con prefijo.
  Future<List<Float32List>> embedTexts(
    List<String> texts, {
    int maxLength = 256,
  });

  /// Libera sesión ONNX, tokenizador y worker Isolate.
  Future<void> dispose();
}

/// Crea la implementación adecuada para la plataforma actual.
OnnxEmbeddingRunner createOnnxEmbeddingRunner() =>
    impl.createPlatformOnnxEmbeddingRunner();
