import 'dart:math';
import 'dart:typed_data';

/// Generador puro RFC 9562 `UUIDv7` (ordenable cronológicamente, sin dependencias).
///
/// Formato canónico en minúsculas `xxxxxxxx-xxxx-7xxx-[89ab]xxx-xxxxxxxxxxxx`,
/// compatible con el ADR 0006 y los JSON Schemas `v1` de plantillas y notas.
class UuidV7 {
  UuidV7._();

  static final Random _secureRandom = Random.secure();
  static final RegExp _uuidV7Pattern = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  );

  /// Valida si [value] cumple estrictamente el formato UUIDv7 en minúsculas.
  static bool isValid(String value) => _uuidV7Pattern.hasMatch(value);

  /// Genera un nuevo UUIDv7 usando el instante UTC actual (o [timestamp]).
  static String generate({DateTime? timestamp, Random? random}) {
    final rng = random ?? _secureRandom;
    final ms = (timestamp ?? DateTime.now()).toUtc().millisecondsSinceEpoch;

    final bytes = Uint8List(16);
    // 48 bits de timestamp Unix en milisegundos (big-endian).
    bytes[0] = (ms >> 40) & 0xFF;
    bytes[1] = (ms >> 32) & 0xFF;
    bytes[2] = (ms >> 24) & 0xFF;
    bytes[3] = (ms >> 16) & 0xFF;
    bytes[4] = (ms >> 8) & 0xFF;
    bytes[5] = ms & 0xFF;

    for (var i = 6; i < 16; i++) {
      bytes[i] = rng.nextInt(256);
    }

    // Versión 7 (0111xxxx en byte 6) y variante RFC 4122/9562 (10xxxxxx en byte 8).
    bytes[6] = (bytes[6] & 0x0F) | 0x70;
    bytes[8] = (bytes[8] & 0x3F) | 0x80;

    return _format(bytes);
  }

  static String _format(Uint8List bytes) {
    final hex = StringBuffer();
    for (var i = 0; i < 16; i++) {
      if (i == 4 || i == 6 || i == 8 || i == 10) {
        hex.write('-');
      }
      hex.write(bytes[i].toRadixString(16).padLeft(2, '0'));
    }
    return hex.toString();
  }
}
