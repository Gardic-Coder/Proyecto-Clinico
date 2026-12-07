import 'dart:collection';
import 'dart:typed_data';

import 'onnx_embedder.dart';

/// Servicio local de embeddings para `intfloat/multilingual-e5-small` (384 dims)
/// con prefijos obligatorios (`query: ` / `passage: `) y caché LRU en RAM (#238).
///
/// Regla dura del contrato (`docs/rag/guia-integracion-offline.md`):
/// - Consultas, frases OCR/dictadas y anclas de sección usan `query: `.
/// - Documentos, notas clínicas históricas y descriptores indexados usan `passage: `.
/// - Todos los vectores resultantes están normalizados L2; la similitud coseno
///   equivale al producto punto directo.
class LocalEmbeddingService {
  LocalEmbeddingService({
    OnnxEmbeddingRunner? runner,
    this.maxCacheEntries = 512,
    this.maxLength = 256,
  }) : _runner = runner ?? createOnnxEmbeddingRunner();

  static const int embeddingDim = 384;
  static const String queryPrefix = 'query: ';
  static const String passagePrefix = 'passage: ';

  final OnnxEmbeddingRunner _runner;
  final int maxCacheEntries;
  final int maxLength;

  final LinkedHashMap<String, Float32List> _cache =
      LinkedHashMap<String, Float32List>();

  int _cacheHits = 0;
  int _cacheMisses = 0;

  bool get isSupported => _runner.isSupported;
  bool get isLoaded => _runner.isLoaded;
  int get cacheSize => _cache.length;
  int get cacheHits => _cacheHits;
  int get cacheMisses => _cacheMisses;

  Future<void> load({
    required String modelPath,
    required String tokenizerPath,
    int intraOpThreads = 2,
    String? libraryPath,
  }) async {
    _cache.clear();
    await _runner.load(
      modelPath: modelPath,
      tokenizerPath: tokenizerPath,
      intraOpThreads: intraOpThreads,
      libraryPath: libraryPath,
    );
  }

  /// Calcula el embedding de una consulta o frase clínica (añade `query: `).
  Future<Float32List> embedQuery(String text) async {
    final list = await embedQueries([text]);
    return list.first;
  }

  /// Calcula el embedding de un documento o nota a indexar (añade `passage: `).
  Future<Float32List> embedPassage(String text) async {
    final list = await embedPassages([text]);
    return list.first;
  }

  /// Calcula embeddings en lote con prefijo `query: ` aprovechando la caché LRU.
  Future<List<Float32List>> embedQueries(List<String> texts) =>
      _embedPrefixed(texts, queryPrefix);

  /// Calcula embeddings en lote con prefijo `passage: ` aprovechando la caché LRU.
  Future<List<Float32List>> embedPassages(List<String> texts) =>
      _embedPrefixed(texts, passagePrefix);

  Future<List<Float32List>> _embedPrefixed(
    List<String> texts,
    String prefix,
  ) async {
    if (texts.isEmpty) return const [];
    final prefixed = [for (final t in texts) '$prefix${t.trim()}'];
    final results = List<Float32List?>.filled(prefixed.length, null);
    final missingKeys = <String>[];
    final missingIndices = <String, List<int>>{};

    for (var i = 0; i < prefixed.length; i++) {
      final key = prefixed[i];
      final cached = _getCached(key);
      if (cached != null) {
        _cacheHits++;
        results[i] = cached;
      } else {
        _cacheMisses++;
        final bucket = missingIndices[key];
        if (bucket == null) {
          missingKeys.add(key);
          missingIndices[key] = [i];
        } else {
          bucket.add(i);
        }
      }
    }

    if (missingKeys.isNotEmpty) {
      // Lotes pequeños (máx 16) para mantener baja la latencia y el pico de RAM.
      const chunkSize = 16;
      for (var start = 0; start < missingKeys.length; start += chunkSize) {
        final end = (start + chunkSize).clamp(0, missingKeys.length);
        final chunk = missingKeys.sublist(start, end);
        final computed = await _runner.embedTexts(chunk, maxLength: maxLength);
        for (var j = 0; j < chunk.length; j++) {
          final key = chunk[j];
          final vec = computed[j];
          _putCache(key, vec);
          for (final idx in missingIndices[key]!) {
            results[idx] = vec;
          }
        }
      }
    }

    return [for (final r in results) r!];
  }

  Float32List? _getCached(String key) {
    final existing = _cache.remove(key);
    if (existing != null) {
      _cache[key] = existing; // Refrescar posición LRU.
    }
    return existing;
  }

  void _putCache(String key, Float32List value) {
    _cache.remove(key);
    _cache[key] = value;
    while (_cache.length > maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  void clearCache() {
    _cache.clear();
  }

  /// Producto punto de dos vectores ya normalizados L2 (= similitud coseno).
  static double cosineSimilarity(Float32List a, Float32List b) {
    final n = a.length < b.length ? a.length : b.length;
    var sum = 0.0;
    for (var i = 0; i < n; i++) {
      sum += a[i] * b[i];
    }
    return sum;
  }

  /// Producto punto contra un vector contiguo dentro de una matriz plana [matrix]
  /// (por ejemplo todos los embeddings de `chunks` o `cie10` concatenados).
  static double dotMatrixRow(
    Float32List query,
    Float32List matrix,
    int rowOffset,
    int dim,
  ) {
    var sum = 0.0;
    for (var i = 0; i < dim; i++) {
      sum += query[i] * matrix[rowOffset + i];
    }
    return sum;
  }

  Future<void> dispose() async {
    _cache.clear();
    await _runner.dispose();
  }
}
