import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/features/notebook/clinical_text_normalizer.dart';

void main() {
  test('corrige mezcla de mayúsculas/minúsculas y espacios antes de coma', () {
    const input =
        'GENERAL: niega fiebRE , PÉRDIDA DE PESO, DIAFORESIS, ASTENIA.\n'
        'CABEZA: niega CEFALEA , VÉRTIGOS, ALOPECIA.\n'
        'ABDOMEN: GLOBOSO A EXPENSAS DE PANÍCULO adiposo, BLANDO.';

    final out = ClinicalTextNormalizer.normalize(input);

    expect(
      out,
      'General: niega fiebre, pérdida de peso, diaforesis, astenia.\n'
      'Cabeza: niega cefalea, vértigos, alopecia.\n'
      'Abdomen: globoso a expensas de panículo adiposo, blando.',
    );
  });

  test('preserva siglas clínicas, unidades y estudios en mayúsculas', () {
    const input =
        'CARDIOVASCULAR: R1 DE INTENSIDAD NORMAL, R2 NORMAL, NO SOPLO.\n'
        'SIGNOS: TA 120/80 MMHG, FC 72 LPM, SATO2 98% AA.\n'
        'PLAN: SOLICITAR RX DE TÓRAX PA Y ECG. ANTECEDENTE DE HTA Y DM2 EN TRATAMIENTO VO.';

    final out = ClinicalTextNormalizer.normalize(input);

    expect(
      out,
      'Cardiovascular: R1 de intensidad normal, R2 normal, no soplo.\n'
      'Signos: TA 120/80 mmHg, FC 72 lpm, SatO2 98% AA.\n'
      'Plan: solicitar RX de tórax PA y ECG. Antecedente de HTA y DM2 en tratamiento VO.',
    );
  });
}
