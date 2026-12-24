import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/api/server_url.dart';
import 'package:mednexo/security/tls_pinning.dart';

String _fakePin(int seed) =>
    base64Encode(Uint8List.fromList(List<int>.generate(32, (i) => (i + seed) & 0xff)));

/// Construye un DER X.509 sintético mínimo (Certificate -> TBSCertificate ->
/// version, serial, sig, issuer, validity, subject, subjectPublicKeyInfo)
/// para probar `extractSpkiFromX509Der`.
Uint8List _buildMinimalSyntheticCertDer(Uint8List spkiInnerBytes) {
  Uint8List tlv(int tag, List<int> content) {
    final len = content.length;
    if (len < 0x80) {
      return Uint8List.fromList([tag, len, ...content]);
    }
    return Uint8List.fromList([
      tag,
      0x82,
      (len >> 8) & 0xff,
      len & 0xff,
      ...content,
    ]);
  }

  final version = tlv(0xA0, tlv(0x02, [0x02])); // v3
  final serial = tlv(0x02, [0x01]);
  final sigAlg = tlv(0x30, [0x05, 0x00]);
  final issuer = tlv(0x30, []);
  final validity = tlv(0x30, []);
  final subject = tlv(0x30, []);
  final spki = tlv(0x30, spkiInnerBytes);

  final tbs = tlv(0x30, [
    ...version,
    ...serial,
    ...sigAlg,
    ...issuer,
    ...validity,
    ...subject,
    ...spki,
  ]);
  return tlv(0x30, [...tbs, ...sigAlg, ...tlv(0x03, [0x00, 0x01])]);
}

void main() {
  final primaryPin = _fakePin(1);
  final backupPin = _fakePin(2);
  final attackerPin = _fakePin(99);
  final expiry = DateTime.utc(2027, 6, 1);

  group('SEC-03b TLS SPKI Certificate Pinning (#151)', () {
    test('exige al menos 2 pins SPKI válidos (primario + backup)', () {
      expect(
        () => TlsPinSet(spkiSha256Pins: {primaryPin}, expiresAt: expiry),
        throwsArgumentError,
      );
      expect(
        () => TlsPinSet(
          spkiSha256Pins: {'not-base64!!!', backupPin},
          expiresAt: expiry,
        ),
        throwsArgumentError,
      );
    });

    test('acepta pin primario, acepta rotación al backup y rechaza pin desconocido',
        () {
      final evaluator = TlsPinEvaluator(
        pinSet: TlsPinSet(
          spkiSha256Pins: {primaryPin, backupPin},
          expiresAt: expiry,
        ),
        clock: () => DateTime.utc(2026, 12, 23),
      );

      // Pin primario válido
      expect(
        evaluator.evaluate(
          host: ServerUrl.productionHost,
          presentedSpkiPinBase64: primaryPin,
        ),
        TlsPinDecision.matchedPin,
      );

      // Rotación al backup pin sin nueva APK
      expect(
        evaluator.evaluate(
          host: ServerUrl.productionHost,
          presentedSpkiPinBase64: backupPin,
        ),
        TlsPinDecision.matchedPin,
      );

      // Certificado MITM con pin desconocido -> rechazado con aviso local-first
      final rejected = evaluator.evaluate(
        host: ServerUrl.productionHost,
        presentedSpkiPinBase64: attackerPin,
      );
      expect(rejected, TlsPinDecision.rejectedPinMismatch);
      expect(rejected.isAllowed, isFalse);
      expect(evaluator.lastWarning, contains('notas locales cifradas'));
    });

    test('rechaza siempre hosts fuera de la allowlist incluso con kill switch o expiración',
        () {
      final evaluator = TlsPinEvaluator(
        pinSet: TlsPinSet(
          spkiSha256Pins: {primaryPin, backupPin},
          expiresAt: DateTime.utc(2026, 1, 1), // expirado
          killSwitchDisabled: true,
        ),
        clock: () => DateTime.utc(2026, 12, 23),
      );

      final decision = evaluator.evaluate(
        host: 'evil.example.com',
        presentedSpkiPinBase64: primaryPin,
      );
      expect(decision, TlsPinDecision.rejectedHostNotAllowed);
      expect(decision.isAllowed, isFalse);
    });

    test('fail-open controlado por expiración o kill switch funciona solo en host oficial',
        () {
      final pinSet = TlsPinSet(
        spkiSha256Pins: {primaryPin, backupPin},
        expiresAt: DateTime.utc(2026, 12, 20),
        failOpenOnExpiry: true,
      );
      final evaluator = TlsPinEvaluator(
        pinSet: pinSet,
        clock: () => DateTime.utc(2026, 12, 23),
      );

      final expiredDecision = evaluator.evaluate(
        host: ServerUrl.productionHost,
        presentedSpkiPinBase64: attackerPin,
      );
      expect(expiredDecision, TlsPinDecision.bypassedExpiredPinSet);
      expect(expiredDecision.isAllowed, isTrue);

      final activeEvaluator = TlsPinEvaluator(
        pinSet: TlsPinSet(
          spkiSha256Pins: {primaryPin, backupPin},
          expiresAt: expiry,
        ),
        clock: () => DateTime.utc(2026, 12, 23),
      );
      activeEvaluator.setKillSwitchDisabled(true);
      expect(
        activeEvaluator.evaluate(
          host: ServerUrl.productionHost,
          presentedSpkiPinBase64: attackerPin,
        ),
        TlsPinDecision.bypassedKillSwitch,
      );
    });

    test('PWA queda declarada fuera de alcance (delegado al navegador)', () {
      final evaluator = TlsPinEvaluator(
        pinSet: TlsPinSet(
          spkiSha256Pins: {primaryPin, backupPin},
          expiresAt: expiry,
        ),
        isWebPlatform: true,
      );

      expect(
        evaluator.evaluate(
          host: ServerUrl.productionHost,
          presentedSpkiPinBase64: attackerPin,
        ),
        TlsPinDecision.bypassedPlatformPwa,
      );
    });

    test('extrae SubjectPublicKeyInfo de DER X.509 y calcula pin SHA-256 determinístico',
        () async {
      final spkiContent = Uint8List.fromList([0x06, 0x03, 0x2A, 0x03, 0x04]);
      final certDer = _buildMinimalSyntheticCertDer(spkiContent);

      final extracted = TlsPinEvaluator.extractSpkiFromX509Der(certDer);
      expect(extracted, isNotNull);
      expect(extracted!.first, equals(0x30)); // SEQUENCE

      final pin = await TlsPinEvaluator.computeSpkiSha256Pin(extracted);
      expect(base64Decode(pin), hasLength(32));

      // DER truncado/corrupto devuelve null de forma segura
      expect(
        TlsPinEvaluator.extractSpkiFromX509Der(Uint8List.fromList([0x30, 0x02])),
        isNull,
      );
    });
  });
}
