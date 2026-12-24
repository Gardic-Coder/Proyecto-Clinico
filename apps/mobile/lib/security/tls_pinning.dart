/// Certificate Pinning SPKI SHA-256 con rotación segura y fail-open controlado
/// (#151, SEC-03b, Ola 4).
///
/// Reglas de diseño:
/// - Pinning por **SPKI** (SubjectPublicKeyInfo, SHA-256 base64), nunca por
///   certificado leaf completo.
/// - Exige al menos **2 pins activos** (primario + backup) para permitir
///   rotación sin interrupción.
/// - **Fail-open controlado / kill switch:** si el pin-set caduca o se activa
///   el kill switch remoto, la validación delega en HTTPS + trust store del SO
///   únicamente para el host oficial permitido (`ServerUrl.productionHost`).
///   Nunca desactiva la allowlist de hosts ni permite tráfico HTTP claro.
/// - **Local-first preservado:** un fallo de pinning solo afecta llamadas HTTP,
///   nunca bloquea el acceso a notas cifradas locales.
/// - **PWA fuera de alcance:** en navegadores la confianza TLS pertenece al
///   trust store del navegador y el pinning devuelve [TlsPinDecision.bypassedPlatformPwa].
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../api/server_url.dart';

/// Resultado detallado de evaluar un pin SPKI presentado por el servidor.
enum TlsPinDecision {
  matchedPin,
  bypassedPlatformPwa,
  bypassedKillSwitch,
  bypassedExpiredPinSet,
  rejectedHostNotAllowed,
  rejectedPinMismatch,
}

extension TlsPinDecisionX on TlsPinDecision {
  bool get isAllowed =>
      this == TlsPinDecision.matchedPin ||
      this == TlsPinDecision.bypassedPlatformPwa ||
      this == TlsPinDecision.bypassedKillSwitch ||
      this == TlsPinDecision.bypassedExpiredPinSet;
}

/// Configuración inmutable de un conjunto de pins SPKI SHA-256 (base64).
class TlsPinSet {
  TlsPinSet({
    this.host = ServerUrl.productionHost,
    required Set<String> spkiSha256Pins,
    required this.expiresAt,
    this.failOpenOnExpiry = true,
    this.killSwitchDisabled = false,
  }) : spkiSha256Pins = Set<String>.unmodifiable(spkiSha256Pins) {
    if (host.trim().isEmpty) {
      throw ArgumentError('El host del pin-set no puede estar vacío.');
    }
    if (this.spkiSha256Pins.length < 2) {
      throw ArgumentError(
        'SEC-03b exige al menos 2 pins SPKI activos (primario + backup).',
      );
    }
    for (final pin in this.spkiSha256Pins) {
      _validateBase64Sha256Pin(pin);
    }
  }

  final String host;
  final Set<String> spkiSha256Pins;
  final DateTime expiresAt;
  final bool failOpenOnExpiry;
  final bool killSwitchDisabled;

  TlsPinSet copyWith({
    Set<String>? spkiSha256Pins,
    DateTime? expiresAt,
    bool? failOpenOnExpiry,
    bool? killSwitchDisabled,
  }) {
    return TlsPinSet(
      host: host,
      spkiSha256Pins: spkiSha256Pins ?? this.spkiSha256Pins,
      expiresAt: expiresAt ?? this.expiresAt,
      failOpenOnExpiry: failOpenOnExpiry ?? this.failOpenOnExpiry,
      killSwitchDisabled: killSwitchDisabled ?? this.killSwitchDisabled,
    );
  }

  static void _validateBase64Sha256Pin(String pin) {
    try {
      final decoded = base64Decode(pin);
      if (decoded.length != 32) {
        throw ArgumentError(
          'Pin SPKI SHA-256 inválido: debe decodificar a 32 bytes.',
        );
      }
    } on FormatException {
      throw ArgumentError('Pin SPKI inválido: no es base64 válido.');
    }
  }
}

/// Evaluador puro (compatible con Android, iOS y pruebas unitarias) de
/// certificate pinning SPKI SHA-256.
class TlsPinEvaluator {
  TlsPinEvaluator({
    required TlsPinSet pinSet,
    this.isWebPlatform = false,
    DateTime Function()? clock,
  })  : _activePinSet = pinSet,
        _clock = clock ?? (() => DateTime.now().toUtc());

  TlsPinSet _activePinSet;
  final bool isWebPlatform;
  final DateTime Function() _clock;

  String? _lastWarning;
  TlsPinSet get pinSet => _activePinSet;
  String? get lastWarning => _lastWarning;

  /// Actualiza el kill switch en caliente (p. ej. ante rotación imprevista de
  /// CA del edge) sin requerir nueva APK.
  void setKillSwitchDisabled(bool disabled) {
    _activePinSet = _activePinSet.copyWith(killSwitchDisabled: disabled);
  }

  /// Calcula el hash SHA-256 en base64 de unos bytes DER de SubjectPublicKeyInfo.
  static Future<String> computeSpkiSha256Pin(Uint8List spkiDerBytes) async {
    final hash = await Sha256().hash(spkiDerBytes);
    return base64Encode(hash.bytes);
  }

  /// Evalúa si el pin SPKI presentado para [host] es aceptable.
  ///
  /// Nunca permite hosts fuera de la allowlist ([TlsPinSet.host]), ni siquiera
  /// cuando el kill switch o la expiración fail-open están activos.
  TlsPinDecision evaluate({
    required String host,
    required String presentedSpkiPinBase64,
    DateTime? now,
  }) {
    final normalizedHost = host.trim().toLowerCase();
    if (normalizedHost != _activePinSet.host.toLowerCase()) {
      _lastWarning = 'Host TLS fuera de la allowlist configurada.';
      return TlsPinDecision.rejectedHostNotAllowed;
    }

    if (isWebPlatform) {
      _lastWarning = null;
      return TlsPinDecision.bypassedPlatformPwa;
    }

    if (_activePinSet.killSwitchDisabled) {
      _lastWarning =
          'Pinning TLS en modo fail-open controlado por kill switch; '
          'se mantiene HTTPS + trust store del sistema.';
      return TlsPinDecision.bypassedKillSwitch;
    }

    final current = (now ?? _clock()).toUtc();
    if (!current.isBefore(_activePinSet.expiresAt.toUtc())) {
      if (_activePinSet.failOpenOnExpiry) {
        _lastWarning =
            'Los pins TLS expiraron; se usa trust store del sistema hasta '
            'actualizar la app. Tus notas locales siguen disponibles.';
        return TlsPinDecision.bypassedExpiredPinSet;
      }
      _lastWarning = 'Los pins TLS expiraron y fail-open está deshabilitado.';
      return TlsPinDecision.rejectedPinMismatch;
    }

    for (final candidate in _activePinSet.spkiSha256Pins) {
      if (_constantTimeEquals(candidate, presentedSpkiPinBase64)) {
        _lastWarning = null;
        return TlsPinDecision.matchedPin;
      }
    }

    _lastWarning =
        'Certificado TLS rechazado por pin SPKI desconocido. '
        'Tus notas locales cifradas siguen disponibles sin conexión.';
    return TlsPinDecision.rejectedPinMismatch;
  }

  /// Extrae los bytes DER de `SubjectPublicKeyInfo` desde un certificado X.509
  /// codificado en DER (`Certificate ::= SEQUENCE { tbsCertificate, ... }`).
  ///
  /// Devuelve `null` si el DER está malformado.
  static Uint8List? extractSpkiFromX509Der(Uint8List certDer) {
    try {
      final root = _readDerTlv(certDer, 0);
      if (root == null || root.tag != 0x30) return null; // Certificate SEQUENCE
      final tbs = _readDerTlv(certDer, root.valueOffset);
      if (tbs == null || tbs.tag != 0x30) return null; // TBSCertificate SEQUENCE

      var offset = tbs.valueOffset;
      final tbsEnd = tbs.nextOffset;

      // Campo opcional [0] EXPLICIT version (tag 0xA0)
      var field = _readDerTlv(certDer, offset);
      if (field == null) return null;
      if (field.tag == 0xA0) {
        offset = field.nextOffset;
        field = _readDerTlv(certDer, offset);
      }

      // 1: serialNumber, 2: signature, 3: issuer, 4: validity, 5: subject
      for (var i = 0; i < 5; i++) {
        if (field == null || field.nextOffset > tbsEnd) return null;
        offset = field.nextOffset;
        field = _readDerTlv(certDer, offset);
      }

      // 6: subjectPublicKeyInfo (SEQUENCE, tag 0x30)
      if (field == null || field.tag != 0x30 || field.nextOffset > tbsEnd) {
        return null;
      }
      return Uint8List.sublistView(certDer, offset, field.nextOffset);
    } catch (_) {
      return null;
    }
  }

  static _DerTlv? _readDerTlv(Uint8List bytes, int offset) {
    if (offset + 2 > bytes.length) return null;
    final tag = bytes[offset];
    final lenByte = bytes[offset + 1];
    int length;
    int valueOffset;
    if ((lenByte & 0x80) == 0) {
      length = lenByte;
      valueOffset = offset + 2;
    } else {
      final numOctets = lenByte & 0x7F;
      if (numOctets == 0 || numOctets > 4 || offset + 2 + numOctets > bytes.length) {
        return null;
      }
      length = 0;
      for (var i = 0; i < numOctets; i++) {
        length = (length << 8) | bytes[offset + 2 + i];
      }
      valueOffset = offset + 2 + numOctets;
    }
    final nextOffset = valueOffset + length;
    if (nextOffset > bytes.length) return null;
    return _DerTlv(
      tag: tag,
      valueOffset: valueOffset,
      nextOffset: nextOffset,
    );
  }

  static bool _constantTimeEquals(String a, String b) {
    final ab = utf8.encode(a);
    final bb = utf8.encode(b);
    if (ab.length != bb.length) return false;
    var diff = 0;
    for (var i = 0; i < ab.length; i++) {
      diff |= ab[i] ^ bb[i];
    }
    return diff == 0;
  }
}

class _DerTlv {
  const _DerTlv({
    required this.tag,
    required this.valueOffset,
    required this.nextOffset,
  });

  final int tag;
  final int valueOffset;
  final int nextOffset;
}
