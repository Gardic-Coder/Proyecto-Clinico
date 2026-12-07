import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

/// Resultado de tokenización lista para alimentar `multilingual-e5-small` ONNX.
class EncodedSequence {
  const EncodedSequence({
    required this.inputIds,
    required this.attentionMask,
  });

  final List<int> inputIds;
  final List<int> attentionMask;

  int get length => inputIds.length;
}

/// Tokenizador SentencePiece Unigram compatible con `tokenizer.json` de
/// `intfloat/multilingual-e5-small` (XLM-RoBERTa / 250 002 piezas).
///
/// Implementa el pre-tokenizador Metaspace (`▁` + `add_prefix_space: true`),
/// programación dinámica de Viterbi para maximizar la log-verosimilitud Unigram
/// y post-procesamiento `<s> ... </s>`.
class UnigramTokenizer {
  UnigramTokenizer._({
    required Map<String, int> tokenToId,
    required Map<String, double> tokenToScore,
    required this.unkId,
    required this.bosId,
    required this.eosId,
    required this.padId,
    required this.maxPieceLength,
    required this.unkScore,
  })  : _tokenToId = Map<String, int>.unmodifiable(tokenToId),
        _tokenToScore = Map<String, double>.unmodifiable(tokenToScore);

  static const String _metaspace = '\u2581'; // '▁'
  static const int defaultMaxLength = 256;

  final Map<String, int> _tokenToId;
  final Map<String, double> _tokenToScore;
  final int unkId;
  final int bosId;
  final int eosId;
  final int padId;
  final int maxPieceLength;
  final double unkScore;

  int get vocabSize => _tokenToId.length;

  /// Carga un `tokenizer.json` desde disco.
  static Future<UnigramTokenizer> fromFile(String path) async {
    final content = await File(path).readAsString();
    return UnigramTokenizer.fromJsonString(content);
  }

  /// Construye el tokenizador a partir del contenido JSON de `tokenizer.json`.
  factory UnigramTokenizer.fromJsonString(String rawJson) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('tokenizer.json inválido: se esperaba objeto');
    }
    return UnigramTokenizer.fromJson(decoded);
  }

  /// Construye el tokenizador desde un mapa ya decodificado (útil en tests).
  factory UnigramTokenizer.fromJson(Map<String, dynamic> json) {
    final model = json['model'];
    if (model is! Map<String, dynamic>) {
      throw const FormatException('tokenizer.json inválido: falta sección model');
    }
    final rawVocab = model['vocab'];
    if (rawVocab is! List) {
      throw const FormatException('tokenizer.json inválido: falta model.vocab');
    }

    final tokenToId = <String, int>{};
    final tokenToScore = <String, double>{};
    var maxLen = 1;
    var minScore = 0.0;

    for (var i = 0; i < rawVocab.length; i++) {
      final entry = rawVocab[i];
      if (entry is! List || entry.length < 2) continue;
      final piece = entry[0] as String;
      final score = (entry[1] as num).toDouble();
      tokenToId[piece] = i;
      tokenToScore[piece] = score;
      if (piece.length > maxLen) {
        maxLen = piece.length;
      }
      if (score < minScore) {
        minScore = score;
      }
    }

    // Tokens especiales explícitos en added_tokens (o defaults de e5-small).
    var bosId = tokenToId['<s>'] ?? 0;
    var padId = tokenToId['<pad>'] ?? 1;
    var eosId = tokenToId['</s>'] ?? 2;
    var unkId = (model['unk_id'] as num?)?.toInt() ?? tokenToId['<unk>'] ?? 3;

    final added = json['added_tokens'];
    if (added is List) {
      for (final item in added) {
        if (item is! Map<String, dynamic>) continue;
        final content = item['content'] as String?;
        final id = (item['id'] as num?)?.toInt();
        if (content == null || id == null) continue;
        tokenToId[content] = id;
        if (content == '<s>') bosId = id;
        if (content == '<pad>') padId = id;
        if (content == '</s>') eosId = id;
        if (content == '<unk>') unkId = id;
      }
    }

    // Penalización de pieza desconocida equivalente a HuggingFace tokenizers
    // (`kUnkPenalty = 10.0` bajo el menor log-score del vocabulario).
    final unkScore = minScore - 10.0;

    return UnigramTokenizer._(
      tokenToId: tokenToId,
      tokenToScore: tokenToScore,
      unkId: unkId,
      bosId: bosId,
      eosId: eosId,
      padId: padId,
      maxPieceLength: math.min(maxLen, 64),
      unkScore: unkScore,
    );
  }

  /// Normaliza espacios y aplica Metaspace (`▁`) según `tokenizer.json`.
  static String normalizeAndMetaspace(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return '';
    final collapsed = trimmed.replaceAll(RegExp(r'\s+'), ' ');
    return '$_metaspace${collapsed.replaceAll(' ', _metaspace)}';
  }

  /// Codifica [text] a `input_ids` y `attention_mask` con `<s>` y `</s>`.
  EncodedSequence encode(String text, {int maxLength = defaultMaxLength}) {
    final normalized = normalizeAndMetaspace(text);
    final pieceIds = normalized.isEmpty ? const <int>[] : _viterbiEncode(normalized);

    final maxContent = math.max(0, maxLength - 2);
    final truncated = pieceIds.length > maxContent
        ? pieceIds.sublist(0, maxContent)
        : pieceIds;

    final ids = <int>[bosId, ...truncated, eosId];
    final mask = List<int>.filled(ids.length, 1);
    return EncodedSequence(inputIds: ids, attentionMask: mask);
  }

  /// Codifica un lote aplicando padding con [padId] al largo máximo del lote.
  ({List<List<int>> inputIds, List<List<int>> attentionMasks}) encodeBatch(
    List<String> texts, {
    int maxLength = defaultMaxLength,
  }) {
    final encoded = [for (final t in texts) encode(t, maxLength: maxLength)];
    var batchMax = 0;
    for (final seq in encoded) {
      if (seq.length > batchMax) batchMax = seq.length;
    }
    if (batchMax == 0) {
      return (inputIds: const [], attentionMasks: const []);
    }

    final ids = <List<int>>[];
    final masks = <List<int>>[];
    for (final seq in encoded) {
      final padCount = batchMax - seq.length;
      if (padCount == 0) {
        ids.add(seq.inputIds);
        masks.add(seq.attentionMask);
      } else {
        ids.add([...seq.inputIds, ...List<int>.filled(padCount, padId)]);
        masks.add([...seq.attentionMask, ...List<int>.filled(padCount, 0)]);
      }
    }
    return (inputIds: ids, attentionMasks: masks);
  }

  List<int> _viterbiEncode(String text) {
    final n = text.length;
    final bestScore = List<double>.filled(n + 1, double.negativeInfinity);
    final bestPrev = List<int>.filled(n + 1, -1);
    final bestId = List<int>.filled(n + 1, unkId);
    bestScore[0] = 0.0;

    for (var i = 0; i < n; i++) {
      final base = bestScore[i];
      if (base == double.negativeInfinity) continue;

      final maxEnd = math.min(n, i + maxPieceLength);
      var matchedChar = false;

      for (var end = i + 1; end <= maxEnd; end++) {
        // Evitar partir pares subrogados UTF-16 a mitad de un codepoint.
        if (end < n && _isLowSurrogate(text.codeUnitAt(end))) {
          continue;
        }
        final piece = text.substring(i, end);
        final id = _tokenToId[piece];
        if (id != null) {
          final score = base + (_tokenToScore[piece] ?? unkScore);
          if (score > bestScore[end]) {
            bestScore[end] = score;
            bestPrev[end] = i;
            bestId[end] = id;
          }
          if (end == _nextCharBoundary(text, i)) {
            matchedChar = true;
          }
        }
      }

      if (!matchedChar) {
        final next = _nextCharBoundary(text, i);
        final score = base + unkScore;
        if (score > bestScore[next]) {
          bestScore[next] = score;
          bestPrev[next] = i;
          bestId[next] = unkId;
        }
      }
    }

    // Backtracking y fusión de `<unk>` consecutivos (comportamiento SentencePiece).
    final reversed = <int>[];
    var pos = n;
    while (pos > 0) {
      final prev = bestPrev[pos];
      if (prev < 0) break;
      final id = bestId[pos];
      if (id != unkId || reversed.isEmpty || reversed.last != unkId) {
        reversed.add(id);
      }
      pos = prev;
    }

    return reversed.reversed.toList(growable: false);
  }

  static bool _isLowSurrogate(int codeUnit) =>
      codeUnit >= 0xDC00 && codeUnit <= 0xDFFF;

  static int _nextCharBoundary(String text, int index) {
    final unit = text.codeUnitAt(index);
    if (unit >= 0xD800 && unit <= 0xDBFF && index + 1 < text.length) {
      return index + 2;
    }
    return index + 1;
  }
}
