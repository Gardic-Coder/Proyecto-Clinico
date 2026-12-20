import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/ai/rag/local_embedding_service.dart';
import 'package:mednexo/ai/rag/onnx_embedder.dart';
import 'package:mednexo/ai/rag/unigram_tokenizer.dart';
import 'package:sqlite3/sqlite3.dart';

class _FakeOnnxRunner implements OnnxEmbeddingRunner {
  bool loaded = false;
  final List<List<String>> calls = [];

  @override
  bool get isSupported => true;

  @override
  bool get isLoaded => loaded;

  @override
  Future<void> load({
    required String modelPath,
    required String tokenizerPath,
    int intraOpThreads = 2,
    String? libraryPath,
  }) async {
    loaded = true;
  }

  @override
  Future<List<Float32List>> embedTexts(
    List<String> texts, {
    int maxLength = 256,
  }) async {
    calls.add(List<String>.from(texts));
    return [for (final t in texts) _deterministicVector(t)];
  }

  @override
  Future<void> dispose() async {
    loaded = false;
  }

  static Float32List _deterministicVector(String text) {
    final vec = Float32List(LocalEmbeddingService.embeddingDim);
    for (var i = 0; i < text.length; i++) {
      vec[text.codeUnitAt(i) % vec.length] += 1.0;
    }
    var normSq = 0.0;
    for (final v in vec) {
      normSq += v * v;
    }
    final norm = math.sqrt(normSq);
    if (norm > 0) {
      for (var i = 0; i < vec.length; i++) {
        vec[i] = vec[i] / norm;
      }
    }
    return vec;
  }
}

void main() {
  group('UnigramTokenizer', () {
    final miniTokenizer = UnigramTokenizer.fromJson({
      'added_tokens': [
        {'id': 0, 'content': '<s>'},
        {'id': 1, 'content': '<pad>'},
        {'id': 2, 'content': '</s>'},
        {'id': 3, 'content': '<unk>'},
      ],
      'model': {
        'type': 'Unigram',
        'unk_id': 3,
        'vocab': [
          ['<s>', 0.0],
          ['<pad>', 0.0],
          ['</s>', 0.0],
          ['<unk>', 0.0],
          ['\u2581', -4.0],
          ['\u2581dolor', -2.0],
          ['\u2581do', -3.5],
          ['lor', -3.5],
          ['\u2581toracico', -2.2],
          ['\u2581de', -1.8],
          ['a', -6.0],
        ],
      },
    });

    test('elige segmentación Viterbi óptima y envuelve con <s> y </s>', () {
      final seq = miniTokenizer.encode('  dolor   toracico  ');
      // <s>=0, ▁dolor=5, ▁toracico=8, </s>=2
      expect(seq.inputIds, [0, 5, 8, 2]);
      expect(seq.attentionMask, [1, 1, 1, 1]);
    });

    test('colapsa secuencias desconocidas en un solo <unk> y respeta maxLength', () {
      final seq = miniTokenizer.encode('xyz dolor', maxLength: 4);
      // <s>=0, ▁=4, <unk>=3 (colapsa x+y+z), ▁dolor=5 -> truncado a maxLength-2 = 2 -> [0, 4, 3, 2]
      expect(seq.inputIds, [0, 4, 3, 2]);
      expect(seq.attentionMask, [1, 1, 1, 1]);
      final full = miniTokenizer.encode('xyz dolor', maxLength: 10);
      expect(full.inputIds, [0, 4, 3, 5, 2]);
    });

    test('encodeBatch aplica padding con <pad>=1 y máscara 0', () {
      final batch = miniTokenizer.encodeBatch(['dolor', 'dolor de toracico']);
      expect(batch.inputIds.length, 2);
      expect(batch.inputIds[0], [0, 5, 2, 1, 1]);
      expect(batch.attentionMasks[0], [1, 1, 1, 0, 0]);
      expect(batch.inputIds[1], [0, 5, 9, 8, 2]);
      expect(batch.attentionMasks[1], [1, 1, 1, 1, 1]);
    });
  });

  group('LocalEmbeddingService', () {
    test('fuerza prefijos query:/passage: y reutiliza caché LRU', () async {
      final runner = _FakeOnnxRunner();
      final service = LocalEmbeddingService(runner: runner, maxCacheEntries: 2);
      await service.load(modelPath: 'm.onnx', tokenizerPath: 't.json');

      final q1 = await service.embedQuery('dolor abdominal');
      final q2 = await service.embedQuery('dolor abdominal');
      final p1 = await service.embedPassage('dolor abdominal');

      expect(runner.calls.length, 2);
      expect(runner.calls[0], ['query: dolor abdominal']);
      expect(runner.calls[1], ['passage: dolor abdominal']);
      expect(LocalEmbeddingService.cosineSimilarity(q1, q2), closeTo(1.0, 1e-6));
      expect(LocalEmbeddingService.cosineSimilarity(q1, p1), lessThan(0.9999));
      expect(service.cacheHits, 1);

      // Evicción LRU (capacidad = 2): al insertar tercero, el primero sale.
      await service.embedQuery('fiebre persistente');
      expect(service.cacheSize, 2);
      expect(runner.calls.length, 3);
      await service.embedQuery('dolor abdominal');
      expect(runner.calls.length, 4);
    });
  });

  group('ONNX Runtime FFI integración real (si existen artefactos locales)', () {
    const modelPath =
        '/home/gardic/Documentos/GitHub/Proyecto/Proyecto-Clinico/infra/models/embeddings/mobile/onnx/model_qint8_avx512_vnni.onnx';
    const tokenizerPath =
        '/home/gardic/Documentos/GitHub/Proyecto/Proyecto-Clinico/infra/models/embeddings/mobile/onnx/tokenizer.json';
    const ragDbPath =
        '/home/gardic/Documentos/GitHub/Proyecto/Proyecto-Clinico/infra/models/rag/v0.1.0/05_release/v0.1.0/rag_ligero.db';
    const ortLibPath =
        '/home/gardic/.pub-cache/hosted/pub.dev/sherpa_onnx_linux-2.0.3/linux/x64/libonnxruntime.so';

    final hasLocalArtifacts = Platform.isLinux &&
        File(modelPath).existsSync() &&
        File(tokenizerPath).existsSync() &&
        File(ragDbPath).existsSync() &&
        File(ortLibPath).existsSync();

    test(
      'calcula embedding e5-small real con paridad numérica contra rag_ligero.db',
      () async {
        final service = LocalEmbeddingService();
        addTearDown(service.dispose);

        await service.load(
          modelPath: modelPath,
          tokenizerPath: tokenizerPath,
          libraryPath: ortLibPath,
        );

        final db = sqlite3.open(ragDbPath, mode: OpenMode.readOnly);
        addTearDown(db.close);
        final rows = db.select(
          "SELECT code, description, embedding FROM cie10 WHERE code LIKE 'J18%' AND level >= 2 LIMIT 1",
        );
        expect(rows, isNotEmpty);
        final row = rows.first;
        final code = row['code'] as String;
        final desc = row['description'] as String;
        final blob = row['embedding'] as Uint8List;
        final dbVec = blob.buffer.asFloat32List(blob.offsetInBytes, 384);

        final livePassage = await service.embedPassage('$code $desc');
        final liveQuery = await service.embedQuery('neumonía adquirida en la comunidad');
        final unrelatedQuery = await service.embedQuery('fractura de tobillo derecho');

        expect(livePassage.length, 384);
        final simExact = LocalEmbeddingService.cosineSimilarity(livePassage, dbVec);
        final simRelevant = LocalEmbeddingService.cosineSimilarity(liveQuery, dbVec);
        final simUnrelated = LocalEmbeddingService.cosineSimilarity(unrelatedQuery, dbVec);

        // El vector calculado en vivo debe coincidir estrechamente con rag_ligero.db
        // y distinguir claramente consultas clínicas relevantes vs no relacionadas.
        expect(simExact, greaterThan(0.95));
        expect(simRelevant, greaterThan(simUnrelated));
      },
      skip: !hasLocalArtifacts,
    );
  });
}
