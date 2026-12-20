import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../templates/models/field_type.dart';
import '../../templates/models/note_fragment.dart';
import '../../templates/models/note_models.dart';
import '../../templates/models/template_models.dart';
import '../dlc/dlc_manager.dart';
import '../field_mapping.dart';
import '../heuristic_field_mapper.dart';
import '../pii_filter.dart';
import 'clinical_anchors.dart';
import 'local_embedding_service.dart';

/// Sugerencia CIE-10 obtenida por búsqueda híbrida (densa + FTS5) en `rag_ligero.db` (#241).
class Cie10Suggestion {
  const Cie10Suggestion({
    required this.code,
    required this.description,
    required this.score,
    this.matchedFts = false,
  });

  final String code;
  final String description;
  final double score;
  final bool matchedFts;
}

/// Nota previa del mismo paciente relacionada semánticamente con la nota actual (#242).
class RelatedNoteMatch {
  const RelatedNoteMatch({
    required this.note,
    required this.score,
    required this.excerpt,
  });

  final Note note;
  final double score;
  final String excerpt;
}

/// Cita individual recuperada de `rag_ligero.db` con trazabilidad de fuente y página.
class RagCitation {
  const RagCitation({
    required this.chunkId,
    required this.sourceFile,
    required this.section,
    required this.pageStart,
    required this.pageEnd,
    required this.summary,
    required this.text,
    required this.cosine,
    required this.rrfScore,
  });

  final String chunkId;
  final String sourceFile;
  final String section;
  final int pageStart;
  final int pageEnd;
  final String summary;
  final String text;
  final double cosine;
  final double rrfScore;

  String get pageLabel =>
      pageStart == pageEnd ? 'p. $pageStart' : 'pp. $pageStart–$pageEnd';
}

/// Respuesta del RAG clínico offline con abstención estricta si no hay evidencia suficiente.
class ClinicalRagAnswer {
  const ClinicalRagAnswer({
    required this.query,
    required this.abstained,
    required this.citations,
    required this.latencyMs,
    this.abstentionReason,
  });

  final String query;
  final bool abstained;
  final List<RagCitation> citations;
  final double latencyMs;
  final String? abstentionReason;
}

/// Motor clínico offline (Modo Pro): unifica embeddings ONNX `e5-small`,
/// índice SQLite `rag_ligero.db` (chunks + CIE-10 + FTS5) y vocabulario personal
/// del médico (#239, #241, #242, #225).
class OfflineRagEngine {
  OfflineRagEngine({
    required DlcManager dlcManager,
    LocalEmbeddingService? embeddingService,
    UserVocabularyStore? vocabularyStore,
    this.onnxLibraryPath,
  })  : _dlc = dlcManager,
        _embedder = embeddingService ?? LocalEmbeddingService(),
        _vocab = vocabularyStore ?? UserVocabularyStore();

  // Umbrales calibrados para `intfloat/multilingual-e5-small`
  // (`docs/rag/guia-integracion-offline.md`).
  static const double ragAbstentionCosine = 0.86;
  static const double ragDenseWeight = 0.65;
  static const double ragFtsWeight = 0.35;
  static const int ragRrfK = 60;

  static const double semanticFieldThreshold = 0.85;
  static const double semanticFieldMinMargin = 0.005;
  static const double userVocabBonus = 0.015;

  static const double cie10MinScore = 0.84;
  static const double cie10FtsBoost = 0.015;

  static const double relatedNoteMinScore = 0.84;
  static const double relatedNoteMedianMargin = 0.015;

  final DlcManager _dlc;
  final LocalEmbeddingService _embedder;
  final UserVocabularyStore _vocab;
  final String? onnxLibraryPath;

  Database? _db;
  String? _loadedVersion;
  Future<void>? _loadingFuture;

  // Matrices contiguas en RAM para escaneo coseno rápido (< 15 ms en ARM64).
  List<String> _chunkIds = const [];
  Float32List? _chunkMatrix;

  List<_Cie10Meta> _cie10Meta = const [];
  Float32List? _cie10Matrix;

  DlcManager get dlc => _dlc;
  UserVocabularyStore get vocabularyStore => _vocab;
  bool get isProActive => _dlc.isProActive;
  bool get isReady =>
      _dlc.isProActive &&
      _embedder.isLoaded &&
      _db != null &&
      _loadedVersion == _dlc.installedPaths?.version;

  /// Devuelve el backend de mapeo activo: semántico (Pro) o heurístico (Lite).
  FieldMapBackend activeFieldMapBackend() {
    if (_dlc.isProActive) {
      return SemanticFieldMapBackend(engine: this);
    }
    return const HeuristicFieldMapBackend();
  }

  /// Inicializa perezosamente ONNX Runtime, `rag_ligero.db` y el vocabulario local.
  Future<bool> ensureReady() async {
    if (kIsWeb || !_dlc.isProActive) return false;
    final paths = _dlc.installedPaths;
    if (paths == null || !paths.allExist) return false;

    if (isReady) return true;
    if (_loadingFuture != null) {
      await _loadingFuture;
      return isReady;
    }

    final completer = _loadInternal(paths);
    _loadingFuture = completer;
    try {
      await completer;
    } finally {
      _loadingFuture = null;
    }
    return isReady;
  }

  Future<void> _loadInternal(InstalledDlcPaths paths) async {
    await _vocab.load();
    await unload();

    await _embedder.load(
      modelPath: paths.modelPath,
      tokenizerPath: paths.tokenizerPath,
      libraryPath: onnxLibraryPath,
    );

    final db = sqlite3.open(paths.ragDbPath, mode: OpenMode.readOnly);
    _db = db;
    _loadedVersion = paths.version;
  }

  void _ensureChunksLoaded() {
    if (_chunkMatrix != null || _db == null) return;
    final rows = _db!.select(
      'SELECT chunk_id, embedding FROM chunks WHERE embedding IS NOT NULL',
    );
    final dim = LocalEmbeddingService.embeddingDim;
    final ids = <String>[];
    final matrix = Float32List(rows.length * dim);
    var rowIdx = 0;
    for (final row in rows) {
      final blob = row['embedding'];
      if (blob is! Uint8List || blob.lengthInBytes != dim * 4) continue;
      ids.add(row['chunk_id'] as String);
      final vec = blob.buffer.asFloat32List(blob.offsetInBytes, dim);
      matrix.setRange(rowIdx * dim, (rowIdx + 1) * dim, vec);
      rowIdx++;
    }
    _chunkIds = ids;
    _chunkMatrix = rowIdx == rows.length
        ? matrix
        : Float32List.sublistView(matrix, 0, rowIdx * dim);
  }

  void _ensureCie10Loaded() {
    if (_cie10Matrix != null || _db == null) return;
    final rows = _db!.select(
      "SELECT code, description, embedding FROM cie10 "
      "WHERE level >= 2 AND code NOT LIKE '%-%' AND embedding IS NOT NULL",
    );
    final dim = LocalEmbeddingService.embeddingDim;
    final meta = <_Cie10Meta>[];
    final matrix = Float32List(rows.length * dim);
    var rowIdx = 0;
    for (final row in rows) {
      final blob = row['embedding'];
      if (blob is! Uint8List || blob.lengthInBytes != dim * 4) continue;
      meta.add(
        _Cie10Meta(
          code: row['code'] as String,
          description: row['description'] as String,
        ),
      );
      final vec = blob.buffer.asFloat32List(blob.offsetInBytes, dim);
      matrix.setRange(rowIdx * dim, (rowIdx + 1) * dim, vec);
      rowIdx++;
    }
    _cie10Meta = meta;
    _cie10Matrix = rowIdx == rows.length
        ? matrix
        : Float32List.sublistView(matrix, 0, rowIdx * dim);
  }

  /// Registra una corrección manual del médico para adaptar futuros mapeos.
  Future<void> recordUserVocabularyCorrection({
    required String templateId,
    required String fieldKey,
    required String fragmentText,
  }) {
    return _vocab.recordCorrection(
      templateId: templateId,
      fieldKey: fieldKey,
      rawFragmentText: fragmentText,
    );
  }

  /// Consulta RAG clínica híbrida (densa + FTS5 BM25 con RRF) y abstención estricta (#225).
  Future<ClinicalRagAnswer> queryClinicalRag(
    String query, {
    int topK = 5,
  }) async {
    final watch = Stopwatch()..start();
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      watch.stop();
      return ClinicalRagAnswer(
        query: query,
        abstained: true,
        citations: const [],
        latencyMs: watch.elapsedMicroseconds / 1000.0,
        abstentionReason: 'Escribe una consulta clínica para buscar en las guías.',
      );
    }

    if (!await ensureReady()) {
      watch.stop();
      return ClinicalRagAnswer(
        query: query,
        abstained: true,
        citations: const [],
        latencyMs: watch.elapsedMicroseconds / 1000.0,
        abstentionReason:
            'Descarga y activa el paquete IA Local (Modo Pro) para usar el RAG clínico offline.',
      );
    }

    _ensureChunksLoaded();
    final matrix = _chunkMatrix;
    if (matrix == null || _chunkIds.isEmpty) {
      watch.stop();
      return ClinicalRagAnswer(
        query: query,
        abstained: true,
        citations: const [],
        latencyMs: watch.elapsedMicroseconds / 1000.0,
        abstentionReason: 'El índice clínico local está vacío.',
      );
    }

    final qVec = await _embedder.embedQuery(trimmed);
    final dim = LocalEmbeddingService.embeddingDim;

    // 1) Top-20 denso por similitud coseno.
    final denseScored = <({String chunkId, double cosine})>[];
    for (var i = 0; i < _chunkIds.length; i++) {
      final score =
          LocalEmbeddingService.dotMatrixRow(qVec, matrix, i * dim, dim);
      denseScored.add((chunkId: _chunkIds[i], cosine: score));
    }
    denseScored.sort((a, b) => b.cosine.compareTo(a.cosine));
    final denseTop = denseScored.take(20).toList(growable: false);

    // Regla de seguridad clínica: abstención estricta si top1.cosine < 0.86.
    final top1Cosine = denseTop.isEmpty ? 0.0 : denseTop.first.cosine;
    if (top1Cosine < ragAbstentionCosine) {
      watch.stop();
      return ClinicalRagAnswer(
        query: query,
        abstained: true,
        citations: const [],
        latencyMs: watch.elapsedMicroseconds / 1000.0,
        abstentionReason:
            'No hay evidencia suficiente en las guías clínicas locales para responder con seguridad '
            '(similitud máxima ${top1Cosine.toStringAsFixed(2)} < ${ragAbstentionCosine.toStringAsFixed(2)}).',
      );
    }

    // 2) Top-20 léxico FTS5 BM25.
    final ftsRanks = <String, int>{};
    final ftsQuery = _buildFtsQuery(trimmed);
    if (ftsQuery.isNotEmpty) {
      try {
        final ftsRows = _db!.select(
          'SELECT chunk_id FROM chunks_fts WHERE chunks_fts MATCH ? ORDER BY bm25(chunks_fts) LIMIT 20',
          [ftsQuery],
        );
        for (var i = 0; i < ftsRows.length; i++) {
          ftsRanks[ftsRows[i]['chunk_id'] as String] = i + 1;
        }
      } catch (_) {
        // Si FTS5 rechaza un token especial, continuar solo con denso.
      }
    }

    // 3) Fusión RRF (`0.65/(60+r_dense) + 0.35/(60+r_fts)`).
    final denseRank = <String, int>{};
    final cosineById = <String, double>{};
    for (var i = 0; i < denseTop.length; i++) {
      denseRank[denseTop[i].chunkId] = i + 1;
      cosineById[denseTop[i].chunkId] = denseTop[i].cosine;
    }

    final candidateIds = <String>{...denseRank.keys, ...ftsRanks.keys};
    final fused = <({String chunkId, double rrf, double cosine})>[];
    for (final id in candidateIds) {
      final rd = denseRank[id];
      final rf = ftsRanks[id];
      var rrf = 0.0;
      if (rd != null) rrf += ragDenseWeight / (ragRrfK + rd);
      if (rf != null) rrf += ragFtsWeight / (ragRrfK + rf);
      final cos = cosineById[id] ?? _cosineForChunk(id, qVec);
      fused.add((chunkId: id, rrf: rrf, cosine: cos));
    }
    fused.sort((a, b) => b.rrf.compareTo(a.rrf));

    final selected = fused.take(topK).toList(growable: false);
    final citations = <RagCitation>[];
    for (final item in selected) {
      final rows = _db!.select(
        'SELECT chunk_id, source_file, section, page_start, page_end, summary, text '
        'FROM chunks WHERE chunk_id = ? LIMIT 1',
        [item.chunkId],
      );
      if (rows.isEmpty) continue;
      final r = rows.first;
      citations.add(
        RagCitation(
          chunkId: r['chunk_id'] as String,
          sourceFile: (r['source_file'] as String?) ?? 'Guía clínica',
          section: (r['section'] as String?) ?? '',
          pageStart: (r['page_start'] as int?) ?? 0,
          pageEnd: (r['page_end'] as int?) ?? 0,
          summary: (r['summary'] as String?) ?? '',
          text: (r['text'] as String?) ?? '',
          cosine: item.cosine,
          rrfScore: item.rrf,
        ),
      );
    }

    watch.stop();
    return ClinicalRagAnswer(
      query: query,
      abstained: citations.isEmpty,
      citations: citations,
      latencyMs: watch.elapsedMicroseconds / 1000.0,
    );
  }

  double _cosineForChunk(String chunkId, Float32List qVec) {
    final idx = _chunkIds.indexOf(chunkId);
    if (idx < 0 || _chunkMatrix == null) return 0.0;
    final dim = LocalEmbeddingService.embeddingDim;
    return LocalEmbeddingService.dotMatrixRow(qVec, _chunkMatrix!, idx * dim, dim);
  }

  /// Sugiere códigos CIE-10 desde texto clínico libre filtrando negaciones (#241).
  Future<List<Cie10Suggestion>> suggestCie10(
    String clinicalText, {
    int topK = 5,
  }) async {
    final cleaned = _prepareCie10Query(clinicalText);
    if (cleaned.isEmpty) return const [];
    if (!await ensureReady()) return const [];

    _ensureCie10Loaded();
    final matrix = _cie10Matrix;
    if (matrix == null || _cie10Meta.isEmpty) return const [];

    final qVec = await _embedder.embedQuery(cleaned);
    final dim = LocalEmbeddingService.embeddingDim;

    // FTS5 léxico para boost (+0.015).
    final ftsMatched = <String>{};
    final ftsQuery = _buildFtsQuery(cleaned);
    if (ftsQuery.isNotEmpty) {
      try {
        final ftsRows = _db!.select(
          'SELECT code FROM cie10_fts WHERE cie10_fts MATCH ? ORDER BY bm25(cie10_fts) LIMIT 25',
          [ftsQuery],
        );
        for (final row in ftsRows) {
          ftsMatched.add(row['code'] as String);
        }
      } catch (_) {}
    }

    final normQuery = HeuristicFieldMapper.normalize(cleaned);
    final allowObstetric = _containsAny(normQuery, const [
      'embaraz',
      'gesta',
      'parto',
      'puerper',
      'preeclamps',
      'obstetr',
    ]);
    final allowPerinatal = _containsAny(normQuery, const [
      'neonato',
      'recien nacido',
      'perinatal',
      'prematuro',
    ]);
    final allowTrauma = _containsAny(normQuery, const [
      'caida',
      'fractura',
      'traumat',
      'esguince',
      'herida',
      'golpe',
      'accidente',
      'quemadura',
      'luxacion',
    ]);

    final scored = <Cie10Suggestion>[];
    for (var i = 0; i < _cie10Meta.length; i++) {
      final meta = _cie10Meta[i];
      var score =
          LocalEmbeddingService.dotMatrixRow(qVec, matrix, i * dim, dim);

      final isFts = ftsMatched.contains(meta.code);
      if (isFts) score += cie10FtsBoost;

      // Penalización por capítulos poco pertinentes salvo contexto explícito.
      if (meta.code.isNotEmpty) {
        final ch = meta.code[0];
        if (ch == 'O' && !allowObstetric) {
          score -= 0.06;
        } else if (ch == 'P' && !allowPerinatal) {
          score -= 0.06;
        } else if ((ch == 'V' || ch == 'W' || ch == 'X' || ch == 'Y') &&
            !allowTrauma) {
          score -= 0.07;
        } else if ((ch == 'S' || ch == 'T') && !allowTrauma) {
          score -= 0.04;
        } else if (ch == 'Z') {
          score -= 0.05;
        }
      }

      if (score >= cie10MinScore) {
        scored.add(
          Cie10Suggestion(
            code: meta.code,
            description: meta.description,
            score: score,
            matchedFts: isFts,
          ),
        );
      }
    }

    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored.take(topK).toList(growable: false);
  }

  /// Detecta **solo términos médicos/diagnósticos puntuales** dentro de un texto
  /// libre que tengan correspondencia real en CIE-10 (#241), devolviendo su
  /// rango exacto `[start, end)` para el subrayado azul estilo Word.
  ///
  /// Nunca subraya frases completas de examen normal, negaciones (`niega ...`),
  /// signos vitales, datos demográficos ni indicaciones farmacológicas.
  Future<List<({int start, int end, String term, List<Cie10Suggestion> suggestions})>>
      findCie10TermsInText(String rawText) async {
    if (rawText.trim().length < 4) return const [];
    if (!await ensureReady()) return const [];

    _ensureCie10Loaded();
    final matrix = _cie10Matrix;
    if (matrix == null || _cie10Meta.isEmpty) return const [];

    final candidates = _extractCie10CandidateTerms(rawText);
    if (candidates.isEmpty) return const [];

    final results =
        <({int start, int end, String term, List<Cie10Suggestion> suggestions})>[];
    final dim = LocalEmbeddingService.embeddingDim;

    for (final cand in candidates) {
      // Consultar FTS5 para exigir raíz léxica real en CIE-10 (evita falsos
      // positivos semánticos como "totalmente" -> "Prolapso completo").
      final ftsMatched = <String>{};
      final ftsQuery = _buildFtsQuery(cand.queryTerm);
      if (ftsQuery.isNotEmpty) {
        try {
          final ftsRows = _db!.select(
            'SELECT code FROM cie10_fts WHERE cie10_fts MATCH ? ORDER BY bm25(cie10_fts) LIMIT 25',
            [ftsQuery],
          );
          for (final row in ftsRows) {
            ftsMatched.add(row['code'] as String);
          }
        } catch (_) {}
      }
      if (ftsMatched.isEmpty) continue;

      final qVec = await _embedder.embedQuery(cand.queryTerm);
      final allowTrauma = _traumaKeywordRe.hasMatch(cand.queryTerm);
      final allowObstetric = _obstetricKeywordRe.hasMatch(cand.queryTerm);
      final queryTokens = _meaningfulTokens(cand.queryTerm);
      final minCoverage = queryTokens.length <= 1 ? 0.45 : 0.34;
      final scored = <Cie10Suggestion>[];
      for (var i = 0; i < _cie10Meta.length; i++) {
        final meta = _cie10Meta[i];
        if (!ftsMatched.contains(meta.code)) continue;
        final coverage = _cie10LexicalCoverage(queryTokens, meta.description);
        if (coverage < minCoverage) continue;
        final rawCos =
            LocalEmbeddingService.dotMatrixRow(qVec, matrix, i * dim, dim);
        var score = rawCos + cie10FtsBoost;
        if (meta.code.isNotEmpty) {
          final ch = meta.code[0].toUpperCase();
          if (ch == 'V' || ch == 'W' || ch == 'X' || ch == 'Y') {
            score -= 0.08;
          } else if ((ch == 'S' || ch == 'T') && !allowTrauma) {
            score -= 0.06;
          } else if ((ch == 'O' || ch == 'P') && !allowObstetric) {
            score -= 0.08;
          } else if (ch == 'Z') {
            score -= 0.06;
          }
        }
        if (score < 0.875) continue;
        scored.add(
          Cie10Suggestion(
            code: meta.code,
            description: meta.description,
            score: score.clamp(0.0, 1.0),
            matchedFts: true,
          ),
        );
      }

      if (scored.isEmpty) continue;
      scored.sort((a, b) => b.score.compareTo(a.score));
      results.add((
        start: cand.start,
        end: cand.end,
        term: cand.rawTerm,
        suggestions: scored.take(4).toList(growable: false),
      ));
    }
    return results;
  }

  static final RegExp _traumaKeywordRe = RegExp(
    r'\b(?:herida|fractura|trauma|traumatismo|contusi[oó]n|luxaci[oó]n|'
    r'esguince|quemadura|laceraci[oó]n|golpe|ca[ií]da|accidente|lesi[oó]n)\b',
    caseSensitive: false,
  );

  static final RegExp _obstetricKeywordRe = RegExp(
    r'\b(?:embarazo|gestaci[oó]n|gestante|parto|puerperio|feto|fetal|'
    r'reci[eé]n\s+nacido|neonato|neonatal|prenatal|obst[eé]tric[oa]|ces[aá]rea)\b',
    caseSensitive: false,
  );

  static const Set<String> _coverageStopwords = {
    'de', 'del', 'la', 'las', 'el', 'los', 'un', 'una', 'en', 'con', 'por',
    'para', 'sin', 'no', 'ni', 'y', 'o', 'e', 'a', 'al', 'se', 'su', 'sus',
    'otro', 'otros', 'otra', 'otras', 'especificado', 'especificada',
    'especificados', 'especificadas', 'tipo', 'sitio',
  };

  static Set<String> _meaningfulTokens(String text) {
    final norm = HeuristicFieldMapper.normalize(text);
    return norm
        .split(RegExp(r'\s+'))
        .where((w) => w.length >= 3 && !_coverageStopwords.contains(w))
        .toSet();
  }

  /// Fracción de palabras de contenido de [description] cubiertas por
  /// [queryTokens] (evita que una sola palabra demográfica como "masculinos"
  /// coincida con "Trastorno no especificado de los órganos genitales masculinos").
  static double _cie10LexicalCoverage(
    Set<String> queryTokens,
    String description,
  ) {
    if (queryTokens.isEmpty) return 0.0;
    final descTokens = _meaningfulTokens(description);
    if (descTokens.isEmpty) return 0.0;
    var hits = 0;
    for (final qt in queryTokens) {
      final matched = descTokens.any(
        (dt) => dt == qt || (qt.length >= 5 && dt.startsWith(qt.substring(0, 5))),
      );
      if (matched) hits++;
    }
    return hits / descTokens.length;
  }

  static final RegExp _nonDiagnosticLineRe = RegExp(
    r'^(?:apellidos|nombres|edad|c\.?i\.?|fecha\s+de|lugar\s+de|direcci[oó]n|'
    r'ocupaci[oó]n|grado\s+de|religi[oó]n|estado\s+civil|signos\s+vitales|'
    r'ta\b|pa\b|fc\b|fr\b|sato2|plan\s+de\s+trabajo|terap[eé]utico|educacional|'
    r'paracl[ií]nicos|laboratorios|rx\s+de|alimentaci[oó]n|sue[ñn]o|sexualidad|'
    r'padre|madre|herman[oa]s?|hij[oa]s?|abuel[oa]s?|antecedentes\s+familiares|'
    r'examen\s+f[ií]sico|general\s*:|'
    r'piel|cabeza|ojos?|o[ií]dos?|nariz|orofaringe|cuello|abdomen|mamas|osteoarticular)\b',
    caseSensitive: false,
  );

  static final RegExp _nonDiagnosticTermRe = RegExp(
    r'(?:\b(?:rx|radiograf[ií]a|ecograf[ií]a|eco|tac|tomograf[ií]a|rmn|'
    r'resonancia|ecg|ekg|electrocardiograma|paracl[ií]nicos?|laboratorios?|'
    r'hematolog[ií]a|uroan[aá]lisis|glicemia|creatinina|perfil|gasometr[ií]a|'
    r'hemocultivo|urocultivo|ruidos\s+card[ií]acos?|ruidos\s+hidroa[eé]reos?|'
    r'murmullo\s+vesicular|espacio\s+intercostal|l[ií]nea\s+media|'
    r'pan[ií]culo\s+adiposo|signos\s+men[ií]ngeos?|car[aá]cter\s+normal|'
    r'intensidad\s+normal|buena\s+entrada|sin\s+agregados?|'
    r'facie\s+sim[eé]trica|constituci[oó]n\s+\w+|dec[uú]bito\s+\w+|'
    r'llenado\s+capilar|ox[ií]geno\s+libre|padre|madre|herman[oa]s?|hij[oa]s?)\b)',
    caseSensitive: false,
  );

  static final RegExp _genericAdverbOrStopwordRe = RegExp(
    r'^(?:[a-záéíóúüñ]+mente|normal(?:es)?|general(?:es)?|actual(?:es)?|'
    r'previo|previa|estable|conservado|conservada|presente|presentes|'
    r'ausente|ausentes|positivo|negativo|bueno|buena|regular|moderado|leve|'
    r'severo|agudo|cr[oó]nico|bilateral|unilateral|derecho|izquierdo|'
    r'superior|inferior|anterior|posterior|interno|externo|completo|completa|'
    r'parcial|total|ambos|todas|todos|ninguno|ninguna|'
    r'masculin[oa]s?|femenin[oa]s?|hombre|mujer|fallecid[oa]s?|viv[oa]s?|san[oa]s?)$',
    caseSensitive: false,
  );

  static final RegExp _negationTermRe = RegExp(
    r'^(?:no\b|niega\b|negativ[oa]\b|sin\b|ausencia\s+de\b|descarta\b|'
    r'libre\s+de\b|afebril\b|normoc[eé]falo\b|sim[eé]tric[oa]s?\b|'
    r'conservad[oa]s?\b|permeables?\b|presentes?\b|r[ií]tmic[oa]s?\b|'
    r'blando\b|deprimible\b|vigil\b|consciente\b|orientad[oa]\b)',
    caseSensitive: false,
  );

  static final RegExp _clauseNegationIntroRe = RegExp(
    r'\b(?:niega|sin|no\s+refiere|no\s+presenta|no\s+se\s+auscultan?|'
    r'no\s+se\s+palpan?|ausencia\s+de)\b',
    caseSensitive: false,
  );

  static final RegExp _medicationVerbRe = RegExp(
    r'\b(?:mg|mcg|ml|horas|d[ií]as|v[ií]a\s+oral|sublingual|se\s+indica|'
    r'administrar|solicitar|dieta|control\s+en|orientar)\b',
    caseSensitive: false,
  );

  static final RegExp _leadingFillerRe = RegExp(
    r'^(?:se\s+trata\s+de\s+paciente[^,.;]*?(?:con|por)\s+|'
    r'quien\s+es\s+tra[ií]d[oa]\s+por\s+(?:familiar(?:es)?\s+)?por\s+presentar\s+|'
    r'comienza\s+a\s+presentar\s+|acude\s+por\s+|consulta\s+por\s+|refiere\s+|'
    r'presenta\s+|cuadro\s+compatible\s+con\s+|impresi[oó]n\s+diagn[oó]stica\s*:\s*|'
    r'diagn[oó]sticos?\s+patol[oó]gicos?\s+conocidos?\s*(?:de)?\s*|'
    r'cardiovasculares\s*:\s*|endocrinometab[oó]licos\s*:\s*|'
    r'infectocontagioso\s*:\s*|respiratorio\s*:\s*|neurol[oó]gico\s*:\s*)',
    caseSensitive: false,
  );

  static List<({int start, int end, String rawTerm, String queryTerm})>
      _extractCie10CandidateTerms(String rawText) {
    final out = <({int start, int end, String rawTerm, String queryTerm})>[];
    final seenRanges = <String>{};

    // Recorrer línea por línea para filtrar encabezados no diagnósticos y planes.
    var lineStart = 0;
    while (lineStart < rawText.length) {
      final nl = rawText.indexOf('\n', lineStart);
      final lineEnd = nl < 0 ? rawText.length : nl;
      final line = rawText.substring(lineStart, lineEnd);
      final trimmedLine = line.trim();

      if (trimmedLine.length >= 4 &&
          !_nonDiagnosticLineRe.hasMatch(trimmedLine) &&
          !_medicationVerbRe.hasMatch(trimmedLine)) {
        // Dividir por comas, puntos, punto y coma y " y " para aislar términos,
        // propagando negaciones tipo "niega cefalea, vértigos, alopecia" hasta el punto.
        final sepRe = RegExp(r'[,.;]+|\s+y\s+', caseSensitive: false);
        var cur = 0;
        final pieces = <({int start, int end, String sepAfter})>[];
        for (final m in sepRe.allMatches(line)) {
          pieces.add((start: cur, end: m.start, sepAfter: m.group(0)!));
          cur = m.end;
        }
        pieces.add((start: cur, end: line.length, sepAfter: '.'));

        var negatedClause = false;
        for (final p in pieces) {
          final resetsAfter = p.sepAfter.contains('.') || p.sepAfter.contains(';');
          var s = p.start;
          var e = p.end;
          while (s < e && line[s].trim().isEmpty) {
            s++;
          }
          while (e > s && line[e - 1].trim().isEmpty) {
            e--;
          }
          if (e - s < 4) {
            if (resetsAfter) negatedClause = false;
            continue;
          }

          var segment = line.substring(s, e);
          if (_clauseNegationIntroRe.hasMatch(segment)) {
            negatedClause = true;
          }
          if (negatedClause) {
            if (resetsAfter) negatedClause = false;
            continue;
          }

          // Recortar frases introductorias ("Acude por ", "Cuadro compatible con ")
          // para que el subrayado azul caiga SOLO sobre el término clínico.
          final filler = _leadingFillerRe.firstMatch(segment);
          if (filler != null && filler.end < segment.length - 3) {
            s += filler.end;
            segment = line.substring(s, e).trimLeft();
            s = e - segment.length;
          }

          if (_negationTermRe.hasMatch(segment) ||
              _nonDiagnosticTermRe.hasMatch(segment) ||
              _genericAdverbOrStopwordRe.hasMatch(segment.trim())) {
            if (resetsAfter) negatedClause = false;
            continue;
          }
          final words = segment.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
          if (words.isEmpty || words.length > 6) {
            if (resetsAfter) negatedClause = false;
            continue;
          }

          final norm = HeuristicFieldMapper.normalize(segment);
          final expanded = _colloquialExpansions[norm] ?? segment;
          final absStart = lineStart + s;
          final absEnd = lineStart + e;
          final key = '$absStart:$absEnd';
          if (seenRanges.add(key)) {
            out.add((
              start: absStart,
              end: absEnd,
              rawTerm: segment,
              queryTerm: expanded,
            ));
          }
          if (resetsAfter) negatedClause = false;
        }
      }

      if (nl < 0) break;
      lineStart = nl + 1;
    }

    return out;
  }

  /// Relaciona la consulta/nota actual con historias previas del mismo paciente (#242).
  Future<List<RelatedNoteMatch>> findRelatedPatientNotes({
    required String queryText,
    required List<Note> pastNotes,
    String? excludeNoteId,
    int topK = 5,
  }) async {
    final cleanQuery = PiiFilter().redact(queryText).text.trim();
    if (cleanQuery.length < 4) return const [];
    if (!await ensureReady()) return const [];

    final candidates = <({Note note, String clinicalSummary})>[];
    for (final note in pastNotes) {
      if (excludeNoteId != null && note.id == excludeNoteId) continue;
      final summary = summarizeNoteClinically(note);
      if (summary.isEmpty) continue;
      candidates.add((note: note, clinicalSummary: summary));
    }
    if (candidates.isEmpty) return const [];

    final qVec = await _embedder.embedQuery(cleanQuery);
    final pVecs = await _embedder.embedPassages(
      [for (final c in candidates) c.clinicalSummary],
    );

    final rawMatches = <RelatedNoteMatch>[];
    final scores = <double>[];
    for (var i = 0; i < candidates.length; i++) {
      final score = LocalEmbeddingService.cosineSimilarity(qVec, pVecs[i]);
      scores.add(score);
      final excerpt = candidates[i].clinicalSummary.length > 160
          ? '${candidates[i].clinicalSummary.substring(0, 157)}...'
          : candidates[i].clinicalSummary;
      rawMatches.add(
        RelatedNoteMatch(
          note: candidates[i].note,
          score: score,
          excerpt: excerpt,
        ),
      );
    }

    // Regla calibrada (`docs/rag/guia-integracion-offline.md`):
    // score >= 0.84 Y (score - mediana) >= 0.015 cuando hay >= 3 notas previas.
    var median = 0.0;
    if (scores.length >= 3) {
      final sorted = List<double>.from(scores)..sort();
      median = sorted[sorted.length ~/ 2];
    }

    final filtered = rawMatches.where((m) {
      if (m.score < relatedNoteMinScore) return false;
      if (scores.length >= 3 && (m.score - median) < relatedNoteMedianMargin) {
        return false;
      }
      return true;
    }).toList();

    filtered.sort((a, b) => b.score.compareTo(a.score));
    return filtered.take(topK).toList(growable: false);
  }

  /// Extrae un resumen clínico sin PII de una nota para embeddings históricos.
  static String summarizeNoteClinically(Note note) {
    final parts = <String>[];
    for (final value in note.values) {
      final raw = value.value;
      final text = raw is List
          ? raw.map((e) => '$e').join(', ').trim()
          : '${raw ?? ''}'.trim();
      if (text.isEmpty) continue;
      final keyNorm = value.fieldKey.toLowerCase();
      if (keyNorm.contains('cedula') ||
          keyNorm.contains('nombre') ||
          keyNorm.contains('telefono') ||
          keyNorm.contains('correo') ||
          keyNorm.contains('direccion')) {
        continue;
      }
      parts.add(text);
    }
    if (parts.isEmpty) return '';
    return PiiFilter().redact(parts.join('. ')).text.trim();
  }

  /// Ejecuta el paso semántico de mapeo para los fragmentos no cubiertos por
  /// heurísticas (#239), incorporando anclas clínicas y vocabulario del médico.
  Future<List<FieldMapSuggestion>> _semanticMapFragments({
    required List<NoteFragment> unmapped,
    required TemplateVersion template,
    required Set<String> alreadyClaimedFields,
    required Map<String, ({int start, int end})> globalSpans,
  }) async {
    if (unmapped.isEmpty) return const [];
    if (!await ensureReady()) return const [];

    final sectionTitles = {
      for (final s in template.sections) s.key: s.title,
    };

    // Solo mapear semánticamente hacia campos narrativos (`text`/`multiline`).
    // Números, vitales, fechas, booleanos y selects quedan en el paso heurístico.
    final textFields = template.orderedFields
        .where((f) => f.type == FieldType.text || f.type == FieldType.multiline)
        .toList(growable: false);
    if (textFields.isEmpty) return const [];

    // Construir banco de anclas por campo (anclas canónicas + etiqueta + vocabulario médico).
    final fieldAnchorTexts = <String, List<String>>{};
    final fieldUserCount = <String, int>{};
    final allAnchors = <String>[];
    final anchorOffsets = <String, ({int start, int count})>{};

    for (final field in textFields) {
      final userEx = _vocab.examplesFor(template.templateId, field.key);
      final anchors = ClinicalAnchors.anchorsForField(
        field,
        sectionTitle: sectionTitles[field.sectionKey],
        userExamples: userEx,
      );
      if (anchors.isEmpty) continue;
      fieldAnchorTexts[field.key] = anchors;
      fieldUserCount[field.key] = userEx.length;
      anchorOffsets[field.key] = (start: allAnchors.length, count: anchors.length);
      allAnchors.addAll(anchors);
    }
    if (allAnchors.isEmpty) return const [];

    final anchorVecs = await _embedder.embedQueries(allAnchors);
    final pii = PiiFilter();
    final fragTexts = <String>[
      for (final f in unmapped) pii.redact(f.text).text.trim(),
    ];
    final fragVecs = await _embedder.embedQueries(fragTexts);

    final suggestions = <FieldMapSuggestion>[];

    for (var i = 0; i < unmapped.length; i++) {
      final fragment = unmapped[i];
      if (fragTexts[i].length < 4) continue;
      final fVec = fragVecs[i];

      String? bestFieldKey;
      var bestScore = -1.0;
      var secondScore = -1.0;
      var matchedUserVocab = false;

      for (final field in textFields) {
        final range = anchorOffsets[field.key];
        if (range == null || range.count == 0) continue;

        final userCount = fieldUserCount[field.key] ?? 0;
        var top1 = -1.0;
        var top2 = -1.0;
        var bestIsUser = false;

        for (var j = 0; j < range.count; j++) {
          var sim = LocalEmbeddingService.cosineSimilarity(
            fVec,
            anchorVecs[range.start + j],
          );
          final isUserAnchor = j < userCount;
          if (isUserAnchor) {
            sim += userVocabBonus;
          }
          if (sim > top1) {
            top2 = top1;
            top1 = sim;
            bestIsUser = isUserAnchor;
          } else if (sim > top2) {
            top2 = sim;
          }
        }

        // `top2_mean` calibrado de `guia-integracion-offline.md`.
        final score = range.count >= 2 ? (top1 + top2) / 2.0 : top1;
        if (score > bestScore) {
          secondScore = bestScore;
          bestScore = score;
          bestFieldKey = field.key;
          matchedUserVocab = bestIsUser;
        } else if (score > secondScore) {
          secondScore = score;
        }
      }

      if (bestFieldKey == null) continue;
      final margin = secondScore > 0 ? (bestScore - secondScore) : 1.0;
      if (bestScore < semanticFieldThreshold ||
          (bestScore < 0.865 && margin < semanticFieldMinMargin)) {
        continue;
      }

      // Mapeo de score coseno comprimido (0.85..0.94) a confianza UI (0.68..0.93).
      final normalizedConf =
          (0.68 + ((bestScore - semanticFieldThreshold) / 0.08) * 0.25)
              .clamp(0.65, 0.94);

      final spanInfo = globalSpans[fragment.id];
      suggestions.add(
        FieldMapSuggestion(
          fieldKey: bestFieldKey,
          value: fragment.text.trim(),
          confidence: normalizedConf,
          strategy: matchedUserVocab
              ? 'semantic_user_vocab_e5'
              : 'semantic_e5_small',
          fragmentId: fragment.id,
          sourceSpan: spanInfo == null
              ? null
              : SourceSpan(
                  start: spanInfo.start,
                  end: spanInfo.end,
                  rawText: fragment.text.trim(),
                ),
        ),
      );
    }

    return suggestions;
  }

  /// Libera el modelo ONNX y cierra SQLite (p. ej. al desinstalar el DLC).
  Future<void> unload() async {
    _db?.close();
    _db = null;
    _chunkIds = const [];
    _chunkMatrix = null;
    _cie10Meta = const [];
    _cie10Matrix = null;
    _loadedVersion = null;
    await _embedder.dispose();
  }

  // --- Helpers de preprocesamiento clínico ---

  static final RegExp _negationStartRe = RegExp(
    r'^(?:niega|no\s+refiere|no\s+presenta|sin\s+antecedentes|sin\s+alergias|'
    r'sin\s+fiebre|afebril|normotermic[oa]|no\s+hay|sin\s+signos\s+de)\b',
    caseSensitive: false,
  );

  static const Map<String, String> _colloquialExpansions = {
    'dolor de cabeza': 'cefalea',
    'azucar alta': 'hiperglicemia diabetes mellitus',
    'presion alta': 'hipertension arterial',
    'tension alta': 'hipertension arterial',
    'falta de aire': 'disnea dificultad respiratoria',
    'ahogo': 'disnea',
    'dolor de pecho': 'dolor toracico angina',
    'infeccion de orina': 'infeccion vias urinarias',
    'mal de orin': 'infeccion vias urinarias disuria',
    'gripe': 'infeccion respiratoria aguda',
    'dolor de barriga': 'dolor abdominal',
    'dolor de estomago': 'epigastralgia gastritis',
    'vomitos': 'nauseas y vomitos',
    'diarrea': 'gastroenteritis diarrea',
  };

  static String _prepareCie10Query(String raw) {
    final redacted = PiiFilter().redact(raw).text;
    final clauses = redacted.split(RegExp(r'[.;\n]+'));
    final kept = <String>[];
    for (final c in clauses) {
      final trimmed = c.trim();
      if (trimmed.length < 3) continue;
      if (_negationStartRe.hasMatch(trimmed)) continue;
      kept.add(trimmed);
    }
    var joined = kept.join('. ').trim();
    if (joined.isEmpty) return '';

    final norm = HeuristicFieldMapper.normalize(joined);
    final extraTerms = <String>[];
    for (final entry in _colloquialExpansions.entries) {
      if (norm.contains(entry.key)) {
        extraTerms.add(entry.value);
      }
    }
    if (extraTerms.isNotEmpty) {
      joined = '$joined (${extraTerms.join(', ')})';
    }
    return joined;
  }

  static String _buildFtsQuery(String raw) {
    final tokens = HeuristicFieldMapper.normalize(raw)
        .split(RegExp(r'\s+'))
        .where((t) => t.length >= 3 && !_spanishStopwords.contains(t))
        .take(8)
        .toList(growable: false);
    if (tokens.isEmpty) return '';
    return tokens.map((t) => '"$t"*').join(' OR ');
  }

  static bool _containsAny(String norm, List<String> needles) {
    for (final n in needles) {
      if (norm.contains(n)) return true;
    }
    return false;
  }

  static const Set<String> _spanishStopwords = {
    'con',
    'del',
    'las',
    'los',
    'para',
    'por',
    'que',
    'una',
    'uno',
    'como',
    'desde',
    'hace',
    'paciente',
    'presenta',
    'refiere',
    'acude',
    'consulta',
    'dias',
    'horas',
  };
}

class _Cie10Meta {
  const _Cie10Meta({required this.code, required this.description});

  final String code;
  final String description;
}

/// Backend de mapeo en cascada: Heurístico determinista → Semántico local `e5-small` (#239).
///
/// Garantiza precisión determinista en vitales, números, fechas, booleanos y
/// selects mediante [HeuristicFieldMapBackend] y clasifica los fragmentos
/// narrativos restantes usando `multilingual-e5-small` + anclas calibradas +
/// vocabulario adaptado del médico.
class SemanticFieldMapBackend implements FieldMapBackend {
  const SemanticFieldMapBackend({
    required this.engine,
    this.heuristic = const HeuristicFieldMapBackend(),
  });

  final OfflineRagEngine engine;
  final HeuristicFieldMapBackend heuristic;

  @override
  String get id => 'semantic-e5-small-v1';

  @override
  Set<FieldMapCapability> get capabilities => const {
        FieldMapCapability.semanticLocal,
        FieldMapCapability.heuristic,
      };

  @override
  bool get requiresNetwork => false;

  @override
  Future<FieldMapResult> map(FieldMapRequest request) async {
    final watch = Stopwatch()..start();

    // Paso 1: mapeo heurístico determinista (números, vitales, encabezados explícitos).
    final base = await heuristic.map(request);
    if (base.unmappedFragments.isEmpty || !engine.isProActive) {
      return base;
    }

    // Reconstruir offsets globales para preservar trazabilidad de SourceSpan.
    final ordered = request.fragments
        .where((f) => !f.isDeleted && f.text.trim().isNotEmpty)
        .toList()
      ..sort((a, b) => a.orderIndex.compareTo(b.orderIndex));
    final globalSpans = <String, ({int start, int end})>{};
    var cursor = 0;
    for (var i = 0; i < ordered.length; i++) {
      if (i > 0) cursor += 1;
      final start = cursor;
      cursor += ordered[i].text.length;
      globalSpans[ordered[i].id] = (start: start, end: cursor);
    }

    // Paso 2: clasificación semántica de fragmentos no cubiertos.
    final claimed = <String>{for (final s in base.suggestions) s.fieldKey};
    List<FieldMapSuggestion> semanticSuggestions;
    try {
      semanticSuggestions = await engine._semanticMapFragments(
        unmapped: base.unmappedFragments,
        template: request.template,
        alreadyClaimedFields: claimed,
        globalSpans: globalSpans,
      );
    } catch (_) {
      // Si el modelo ONNX falla por falta de memoria/archivo, degradar a Lite sin perder datos.
      return base;
    }

    final coveredIds = <String>{
      for (final s in semanticSuggestions)
        if (s.fragmentId != null) s.fragmentId!,
    };
    final stillUnmapped = [
      for (final f in base.unmappedFragments)
        if (!coveredIds.contains(f.id)) f,
    ];

    watch.stop();
    return FieldMapResult(
      suggestions: [...base.suggestions, ...semanticSuggestions],
      unmappedFragments: stillUnmapped,
      latencyUs: watch.elapsedMicroseconds,
      backendId: semanticSuggestions.isEmpty ? base.backendId : id,
    );
  }
}
