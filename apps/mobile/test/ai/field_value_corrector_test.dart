import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/ai/field_value_corrector.dart';

void main() {
  const corrector = FieldValueCorrector();

  group('FieldValueCorrector y FieldValidators (#81)', () {
    test('valor ya válido como 12.5 permanece intacto (precisión >= 0.99)', () {
      final validCorpus = <({String raw, CorrectorFieldKind kind, List<String> opts})>[
        (raw: '12.5', kind: CorrectorFieldKind.decimal, opts: const []),
        (raw: '120', kind: CorrectorFieldKind.integer, opts: const []),
        (raw: '2026-12-07', kind: CorrectorFieldKind.date, opts: const []),
        (raw: '07/12/2026', kind: CorrectorFieldKind.date, opts: const []),
        (raw: 'ambulatorio', kind: CorrectorFieldKind.enumeration, opts: const ['ambulatorio', 'observacion']),
        (raw: 'TA 120/80 mmHg', kind: CorrectorFieldKind.text, opts: const []),
        (raw: 'Glucosa 95 mg/dL', kind: CorrectorFieldKind.text, opts: const []),
        (raw: 'Hb 13.4 g/dL', kind: CorrectorFieldKind.text, opts: const []),
      ];

      var untouched = 0;
      for (final item in validCorpus) {
        final res = corrector.correct(
          item.raw,
          kind: item.kind,
          allowedValues: item.opts,
        );
        expect(res.validation.isValid, isTrue);
        expect(res.value, item.raw);
        expect(res.modified, isFalse);
        if (!res.modified) untouched++;
      }
      expect(untouched / validCorpus.length, greaterThanOrEqualTo(0.99));
    });

    test('normaliza coma decimal, espacios, unidades y enum preservando dígitos', () {
      final dec = corrector.correct('  12,5  ', kind: CorrectorFieldKind.decimal);
      expect(dec.value, '12.5');
      expect(dec.validation.isValid, isTrue);
      expect(FieldValidators.extractDigits(dec.original),
          FieldValidators.extractDigits(dec.value));

      final unit = corrector.correct('TA  130/85  mmhg  y  hb 12.8 g/dl',
          kind: CorrectorFieldKind.text);
      expect(unit.value, 'TA 130/85 mmHg y hb 12.8 g/dL');
      expect(FieldValidators.extractDigits(unit.original),
          FieldValidators.extractDigits(unit.value));

      final en = corrector.correct(
        '  OBSERVACIÓN ',
        kind: CorrectorFieldKind.enumeration,
        allowedValues: const ['ambulatorio', 'observacion', 'hospitalizacion'],
      );
      expect(en.value, 'observacion');
      expect(en.validation.isValid, isTrue);
    });

    test('invariante dura: descarta cualquier propuesta que altere dígitos', () {
      final guarded = corrector.guardDigitInvariant(
        '12.5',
        '12.6',
        kind: CorrectorFieldKind.decimal,
      );
      expect(guarded.digitInvariantDiscarded, isTrue);
      expect(guarded.value, '12.5');
      expect(guarded.modified, isFalse);
    });

    test('confusiones tipográficas OCR (0/O, 1/l, 5/S) solo cuando no valida y tipo lo permite', () {
      // Con reparación OCR activa sobre un decimal inválido:
      final fixed = corrector.correct(
        '12.S',
        kind: CorrectorFieldKind.decimal,
        allowOcrTypoRepair: true,
      );
      expect(fixed.validation.isValid, isTrue);
      expect(fixed.value, '12.5');
      expect(fixed.repairedOcrTypo, isTrue);

      final fixedInt = corrector.correct(
        'l4O',
        kind: CorrectorFieldKind.integer,
        min: 50,
        max: 260,
        allowOcrTypoRepair: true,
      );
      expect(fixedInt.validation.isValid, isTrue);
      expect(fixedInt.value, '140');
      expect(fixedInt.repairedOcrTypo, isTrue);

      // Si ya es válido, no se toca aunque allowOcrTypoRepair esté en true.
      final alreadyValid = corrector.correct(
        '12.5',
        kind: CorrectorFieldKind.decimal,
        allowOcrTypoRepair: true,
      );
      expect(alreadyValid.modified, isFalse);
      expect(alreadyValid.repairedOcrTypo, isFalse);
    });

    test('validadores rechazan fechas imposibles, rangos, enums y checksum módulo 11 inválido', () {
      expect(FieldValidators.validateDate('31/02/2026').isValid, isFalse);
      expect(FieldValidators.validateDate('29/02/2025').isValid, isFalse);
      expect(FieldValidators.validateDate('29/02/2024').isValid, isTrue);

      expect(FieldValidators.validateDecimal('45.0', min: 34.0, max: 43.0).isValid, isFalse);
      expect(FieldValidators.validateInteger('300', min: 40, max: 250).isValid, isFalse);
      expect(FieldValidators.validateEnum('desconocido', const ['ambulatorio']).isValid, isFalse);

      // Identificador con checksum módulo 11 válido vs inválido.
      final dv = FieldValidators.computeModulo11CheckDigit('19876543');
      expect(FieldValidators.validateModulo11Id('19876543-$dv').isValid, isTrue);
      final badDv = dv == '0' ? '1' : '0';
      expect(FieldValidators.validateModulo11Id('19876543-$badDv').isValid, isFalse);
    });
  });
}
