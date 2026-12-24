import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'zk_exceptions.dart';
import 'zk_kdf.dart';
import 'zk_random.dart';

/// Frase de recuperación de 256 bits codificada en 24 palabras con checksum
/// SHA-256 de 8 bits (264 bits = 24 × 11 bits, esquema BIP39) (#252).
///
/// - Nunca se envía al servidor ni se incluye en backups `.mnx`.
/// - `toString()` está redactado para evitar fugas accidentales en logs.
/// - Perder tanto la contraseña como esta frase implica pérdida irreversible
///   de los datos cifrados Zero-Knowledge (ADR 0018 §2.7).
class ZkRecoveryPhrase {
  ZkRecoveryPhrase._(this._words, this._entropy);

  static const String wordlistVersion = 'mednexo-es-phonetic-v1';
  static const int wordCount = 24;
  static const int entropyBytesLength = 32;
  static const int _bitsPerWord = 11;

  static final List<String> wordlist = _buildWordlist();
  static final Map<String, int> _wordIndex = <String, int>{
    for (var i = 0; i < wordlist.length; i++) wordlist[i]: i,
  };

  final List<String> _words;
  final Uint8List _entropy;

  /// Lista inmutable de las 24 palabras (solo mostrar en onboarding/exportación).
  List<String> get words => List<String>.unmodifiable(_words);

  /// Representación separada por espacios para guardar offline.
  String get phrase => _words.join(' ');

  /// Copia defensiva de la entropía de 256 bits.
  Uint8List extractEntropy() => Uint8List.fromList(_entropy);

  /// Genera una frase aleatoria de 24 palabras con CSPRNG y checksum de 8 bits.
  static Future<ZkRecoveryPhrase> generate({
    ZkSecureRandom? random,
  }) async {
    final rng = random ?? SystemZkSecureRandom();
    final entropy = rng.nextBytes(entropyBytesLength);
    return fromEntropy(entropy);
  }

  /// Codifica 32 bytes de entropía (256 bits) en 24 palabras con checksum SHA-256.
  static Future<ZkRecoveryPhrase> fromEntropy(Uint8List entropy) async {
    if (entropy.length != entropyBytesLength) {
      throw ZkFormatException(
        'La entropía debe tener 256 bits (${entropy.length * 8} bits).',
      );
    }
    final digest = await Sha256().hash(entropy);
    final checksumByte = digest.bytes[0];

    // 32 bytes de entropía + 1 byte de checksum = 33 bytes = 264 bits = 24 × 11
    final combined = Uint8List(entropyBytesLength + 1)
      ..setRange(0, entropyBytesLength, entropy)
      ..[entropyBytesLength] = checksumByte;

    final words = <String>[];
    for (var i = 0; i < wordCount; i++) {
      final index = _read11Bits(combined, i * _bitsPerWord);
      words.add(wordlist[index]);
    }
    return ZkRecoveryPhrase._(words, Uint8List.fromList(entropy));
  }

  /// Valida formato, pertenencia al diccionario y checksum de 8 bits.
  /// Ante cualquier error lanza [ZkRecoveryPhraseException] genérica.
  static Future<ZkRecoveryPhrase> parse(String input) async {
    final normalized = input
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'\s+'), ' ');
    if (normalized.isEmpty) {
      throw const ZkRecoveryPhraseException();
    }
    final tokens = normalized.split(' ');
    if (tokens.length != wordCount) {
      throw const ZkRecoveryPhraseException();
    }

    final indices = List<int>.filled(wordCount, 0);
    for (var i = 0; i < wordCount; i++) {
      final idx = _wordIndex[tokens[i]];
      if (idx == null) {
        throw const ZkRecoveryPhraseException();
      }
      indices[i] = idx;
    }

    final combined = Uint8List(entropyBytesLength + 1);
    for (var i = 0; i < wordCount; i++) {
      _write11Bits(combined, i * _bitsPerWord, indices[i]);
    }

    final entropy = Uint8List.sublistView(combined, 0, entropyBytesLength);
    final providedChecksum = combined[entropyBytesLength];
    final digest = await Sha256().hash(entropy);
    if (digest.bytes[0] != providedChecksum) {
      throw const ZkRecoveryPhraseException();
    }

    return ZkRecoveryPhrase._(
      List<String>.unmodifiable(tokens),
      Uint8List.fromList(entropy),
    );
  }

  /// Deriva la clave de recuperación de 256 bits con HKDF-SHA256 vinculada a
  /// [userId] para envolver/desenvolver la MK (ADR 0018 §2.6).
  Future<SecretKey> deriveRecoveryKey({required String userId}) async {
    if (userId.trim().isEmpty) {
      throw ArgumentError.value(userId, 'userId', 'No puede estar vacío.');
    }
    final derived = await ZkKdf.hkdfSha256(
      inputKeyMaterial: _entropy,
      salt: utf8.encode('mednexo-zk-recovery-key-v1'),
      info: utf8.encode('recovery|${userId.trim()}'),
      outputLength: 32,
    );
    return SecretKeyData(derived);
  }

  /// Sobrescribe la entropía en memoria.
  void destroy() {
    _entropy.fillRange(0, _entropy.length, 0);
  }

  @override
  String toString() => 'ZkRecoveryPhrase(<24 words redacted>)';

  static int _read11Bits(Uint8List data, int bitOffset) {
    var value = 0;
    for (var b = 0; b < _bitsPerWord; b++) {
      final pos = bitOffset + b;
      final byteIdx = pos >> 3;
      final bitInByte = 7 - (pos & 7);
      final bit = (data[byteIdx] >> bitInByte) & 1;
      value = (value << 1) | bit;
    }
    return value;
  }

  static void _write11Bits(Uint8List data, int bitOffset, int value) {
    for (var b = 0; b < _bitsPerWord; b++) {
      final bit = (value >> (_bitsPerWord - 1 - b)) & 1;
      final pos = bitOffset + b;
      final byteIdx = pos >> 3;
      final bitInByte = 7 - (pos & 7);
      if (bit == 1) {
        data[byteIdx] |= (1 << bitInByte);
      }
    }
  }

  /// Diccionario determinista de exactamente 2048 palabras pronunciables ASCII
  /// sin acentos ni colisiones (64 inicios × 32 finales = 2048 = 2^11).
  static List<String> _buildWordlist() {
    const prefixes = <String>[
      'ba', 'be', 'bi', 'bo', 'bu', 'ca', 'co', 'cu',
      'da', 'de', 'di', 'do', 'du', 'fa', 'fe', 'fi',
      'fo', 'fu', 'ga', 'go', 'gu', 'ja', 'jo', 'ju',
      'la', 'le', 'li', 'lo', 'lu', 'ma', 'me', 'mi',
      'mo', 'mu', 'na', 'ne', 'ni', 'no', 'nu', 'pa',
      'pe', 'pi', 'po', 'pu', 'ra', 're', 'ri', 'ro',
      'ru', 'sa', 'se', 'si', 'so', 'su', 'ta', 'te',
      'ti', 'to', 'tu', 'va', 've', 'vi', 'vo', 'za',
    ];
    const suffixes = <String>[
      'bal', 'bar', 'bel', 'bin', 'bol', 'cal', 'car', 'cel',
      'col', 'cor', 'dal', 'dar', 'del', 'dor', 'fal', 'fel',
      'fin', 'fol', 'gal', 'gen', 'gol', 'lar', 'len', 'lin',
      'lor', 'mal', 'mar', 'men', 'mil', 'mor', 'nal', 'nor',
    ];
    assert(prefixes.length * suffixes.length == 2048);
    return List<String>.unmodifiable(<String>[
      for (final pre in prefixes)
        for (final suf in suffixes) '$pre$suf',
    ]);
  }
}
