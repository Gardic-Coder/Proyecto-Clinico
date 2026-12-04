import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/calculators/calculators.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const expectedCatalogIds = <String>{
    'imc',
    'superficie_corporal',
    'cockcroft_gault',
    'ckd_epi_2021',
    'dosis_peso',
    'edad_gestacional',
    'sodio_corregido',
  };

  late CalculatorRegistry registry;
  final engine = CalculatorEngine();
  final validator = CalculatorValidator();

  setUpAll(() async {
    registry = CalculatorRegistry(officialSource: AssetCalculatorSource());
    await registry.loadAll();
  });

  group('Catálogo inicial oficial (#25) — descubrimiento y validación', () {
    test('descubre las 7 calculadoras oficiales válidas sin errores de esquema', () {
      final officialIds = registry.official.map((d) => d.id).toSet();
      expect(officialIds, containsAll(expectedCatalogIds));
      expect(officialIds.length, greaterThanOrEqualTo(7));

      for (final id in expectedCatalogIds) {
        final def = registry.byId(id);
        expect(def, isNotNull, reason: 'Falta calculadora oficial "$id"');
        expect(def!.origin, CalculatorOrigin.official);
        expect(
          validator.validate(def),
          isEmpty,
          reason: 'Errores de validación en "$id"',
        );
        expect(def.references, isNotEmpty, reason: '"$id" debe incluir referencias');
        expect(def.clinicalNote, isNotNull, reason: '"$id" debe incluir nota clínica');

        // Round-trip JSON completo.
        final reparsed = CalculatorDefinition.fromJsonString(def.toJsonString());
        expect(validator.validate(reparsed), isEmpty);
        expect(reparsed.id, def.id);
      }
    });
  });

  group('1. IMC (imc)', () {
    test('calcula casos de referencia OMS y conversión de unidades', () {
      final def = registry.byId('imc')!;

      final normal = engine.evaluate(def, {
        'peso': CalculatorInputValue.number(70, unit: 'kg'),
        'talla': CalculatorInputValue.number(170, unit: 'cm'),
      });
      expect(normal.isSuccess, isTrue);
      expect(normal.primaryOutput!.formattedValue, '24.2');
      expect(normal.primaryOutput!.unit, 'kg/m²');
      expect(normal.primaryOutput!.interpretation!.label, 'Peso normal');
      expect(
        normal.primaryOutput!.interpretation!.severity,
        InterpretationSeverity.normal,
      );

      final bajoPeso = engine.evaluate(def, {
        'peso': CalculatorInputValue.number(50, unit: 'kg'),
        'talla': CalculatorInputValue.number(1.75, unit: 'm'),
      });
      expect(bajoPeso.isSuccess, isTrue);
      expect(bajoPeso.primaryOutput!.formattedValue, '16.3');
      expect(bajoPeso.primaryOutput!.interpretation!.label, 'Bajo peso');

      final imperial = engine.evaluate(def, {
        'peso': CalculatorInputValue.number(154.32358, unit: 'lb'),
        'talla': CalculatorInputValue.number(66.92913, unit: 'in'),
      });
      expect(imperial.isSuccess, isTrue);
      expect(imperial.primaryOutput!.formattedValue, '24.2');
    });

    test('rechaza valores fuera de rango estricto', () {
      final def = registry.byId('imc')!;
      final res = engine.evaluate(def, {
        'peso': CalculatorInputValue.number(70, unit: 'kg'),
        'talla': CalculatorInputValue.number(20, unit: 'cm'),
      });
      expect(res.isSuccess, isFalse);
      expect(res.fieldErrors.single.inputKey, 'talla');
      expect(res.fieldErrors.single.code, 'out_of_range');
    });
  });

  group('2. Superficie Corporal (superficie_corporal)', () {
    test('calcula Mosteller (primaria) y Du Bois (secundaria) con valores de referencia', () {
      final def = registry.byId('superficie_corporal')!;

      // Adulto estándar: 70 kg, 170 cm -> Mosteller 1.82 m², Du Bois 1.81 m².
      final adulto = engine.evaluate(def, {
        'peso': CalculatorInputValue.number(70, unit: 'kg'),
        'talla': CalculatorInputValue.number(170, unit: 'cm'),
      });
      expect(adulto.isSuccess, isTrue);
      expect(adulto.primaryOutput!.key, 'bsa_mosteller');
      expect(adulto.primaryOutput!.formattedValue, '1.82');
      expect(adulto.primaryOutput!.unit, 'm²');
      expect(adulto.outputByKey('bsa_dubois')!.formattedValue, '1.81');
      expect(adulto.visibleSteps.single.key, 'producto_peso_talla');

      // Pediátrico: 15 kg, 100 cm -> Mosteller sqrt(1500/3600) = 0.65 m².
      final pediatrico = engine.evaluate(def, {
        'peso': CalculatorInputValue.number(15, unit: 'kg'),
        'talla': CalculatorInputValue.number(1.0, unit: 'm'),
      });
      expect(pediatrico.isSuccess, isTrue);
      expect(pediatrico.primaryOutput!.formattedValue, '0.65');

      // Equivalencia en libras y metros.
      final imperial = engine.evaluate(def, {
        'peso': CalculatorInputValue.number(154.32358, unit: 'lb'),
        'talla': CalculatorInputValue.number(1.70, unit: 'm'),
      });
      expect(imperial.isSuccess, isTrue);
      expect(imperial.primaryOutput!.formattedValue, '1.82');
    });

    test('valida rango estricto y alerta suave', () {
      final def = registry.byId('superficie_corporal')!;

      final invalid = engine.evaluate(def, {
        'peso': CalculatorInputValue.number(0.2, unit: 'kg'),
        'talla': CalculatorInputValue.number(170, unit: 'cm'),
      });
      expect(invalid.isSuccess, isFalse);
      expect(invalid.fieldErrors.single.inputKey, 'peso');

      final warning = engine.evaluate(def, {
        'peso': CalculatorInputValue.number(260, unit: 'kg'),
        'talla': CalculatorInputValue.number(180, unit: 'cm'),
      });
      expect(warning.isSuccess, isTrue);
      expect(warning.warnings.single.inputKey, 'peso');
    });
  });

  group('3. Aclaramiento de Creatinina (cockcroft_gault)', () {
    test('calcula hombres y mujeres incluyendo conversión µmol/L y libras', () {
      final def = registry.byId('cockcroft_gault')!;

      // Varón 65 años, 70 kg, Cr 1.0 mg/dL -> (75 * 70) / 72 = 72.9 mL/min.
      final varon = engine.evaluate(def, {
        'edad': CalculatorInputValue.number(65),
        'peso': CalculatorInputValue.number(70, unit: 'kg'),
        'creatinina': CalculatorInputValue.number(1.0, unit: 'mg/dL'),
        'sexo': CalculatorInputValue.select('male'),
      });
      expect(varon.isSuccess, isTrue);
      expect(varon.primaryOutput!.formattedValue, '72.9');
      expect(varon.primaryOutput!.unit, 'mL/min');
      expect(varon.primaryOutput!.interpretation!.severity, InterpretationSeverity.info);

      // Mujer 65 años, 70 kg, Cr 1.0 mg/dL -> 72.9167 * 0.85 = 62.0 mL/min.
      final mujer = engine.evaluate(def, {
        'edad': CalculatorInputValue.number(65),
        'peso': CalculatorInputValue.number(70, unit: 'kg'),
        'creatinina': CalculatorInputValue.number(1.0, unit: 'mg/dL'),
        'sexo': CalculatorInputValue.select('female'),
      });
      expect(mujer.isSuccess, isTrue);
      expect(mujer.primaryOutput!.formattedValue, '62.0');

      // Mujer 75 años, 60 kg (132.277 lb), Cr 176.84 µmol/L (= 2.0 mg/dL) -> 23.0 mL/min.
      final grave = engine.evaluate(def, {
        'edad': CalculatorInputValue.number(75),
        'peso': CalculatorInputValue.number(132.27736, unit: 'lb'),
        'creatinina': CalculatorInputValue.number(176.84, unit: 'µmol/L'),
        'sexo': CalculatorInputValue.select('female'),
      });
      expect(grave.isSuccess, isTrue);
      expect(grave.primaryOutput!.formattedValue, '23.0');
      expect(
        grave.primaryOutput!.interpretation!.severity,
        InterpretationSeverity.critical,
      );
      expect(grave.unitConversions.length, 2);
    });

    test('rechaza edades pediátricas (< 18 años)', () {
      final def = registry.byId('cockcroft_gault')!;
      final res = engine.evaluate(def, {
        'edad': CalculatorInputValue.number(12),
        'peso': CalculatorInputValue.number(45, unit: 'kg'),
        'creatinina': CalculatorInputValue.number(0.8, unit: 'mg/dL'),
        'sexo': CalculatorInputValue.select('male'),
      });
      expect(res.isSuccess, isFalse);
      expect(res.fieldErrors.single.inputKey, 'edad');
      expect(res.fieldErrors.single.code, 'out_of_range');
    });
  });

  group('4. TFG estimada CKD-EPI 2021 (ckd_epi_2021)', () {
    test('valida ambas ramas de ratio (Cr/κ <= 1 y > 1) y estadios KDIGO', () {
      final def = registry.byId('ckd_epi_2021')!;

      // Mujer 50 años, Cr 88.42 µmol/L (= 1.0 mg/dL, ratio > 1) -> ~68.6 mL/min/1.73m² (G2).
      final mujerG2 = engine.evaluate(def, {
        'creatinina': CalculatorInputValue.number(88.42, unit: 'µmol/L'),
        'edad': CalculatorInputValue.number(50),
        'sexo': CalculatorInputValue.select('female'),
      });
      expect(mujerG2.isSuccess, isTrue);
      expect(mujerG2.primaryOutput!.roundedNumber, closeTo(68.6, 0.1));
      expect(mujerG2.primaryOutput!.unit, 'mL/min/1.73m²');
      expect(mujerG2.primaryOutput!.interpretation!.label, startsWith('G2'));

      // Varón 30 años, Cr 0.8 mg/dL (ratio <= 1) -> ~122.1 mL/min/1.73m² (G1).
      final varonG1 = engine.evaluate(def, {
        'creatinina': CalculatorInputValue.number(0.8, unit: 'mg/dL'),
        'edad': CalculatorInputValue.number(30),
        'sexo': CalculatorInputValue.select('male'),
      });
      expect(varonG1.isSuccess, isTrue);
      expect(varonG1.primaryOutput!.roundedNumber, closeTo(122.1, 0.1));
      expect(varonG1.primaryOutput!.interpretation!.label, startsWith('G1'));
      expect(
        varonG1.primaryOutput!.interpretation!.severity,
        InterpretationSeverity.normal,
      );

      // Varón 70 años, Cr 3.5 mg/dL -> ~18.0 mL/min/1.73m² (G4).
      final varonG4 = engine.evaluate(def, {
        'creatinina': CalculatorInputValue.number(3.5, unit: 'mg/dL'),
        'edad': CalculatorInputValue.number(70),
        'sexo': CalculatorInputValue.select('male'),
      });
      expect(varonG4.isSuccess, isTrue);
      expect(varonG4.primaryOutput!.roundedNumber, closeTo(18.0, 0.1));
      expect(varonG4.primaryOutput!.interpretation!.label, startsWith('G4'));
      expect(
        varonG4.primaryOutput!.interpretation!.severity,
        InterpretationSeverity.critical,
      );
    });

    test('rechaza creatinina fuera de rango', () {
      final def = registry.byId('ckd_epi_2021')!;
      final res = engine.evaluate(def, {
        'creatinina': CalculatorInputValue.number(0.05, unit: 'mg/dL'),
        'edad': CalculatorInputValue.number(45),
        'sexo': CalculatorInputValue.select('female'),
      });
      expect(res.isSuccess, isFalse);
      expect(res.fieldErrors.single.inputKey, 'creatinina');
    });
  });

  group('5. Dosis por Peso (dosis_peso)', () {
    test('calcula dosis diaria y por toma con frecuencia por defecto y tope opcional', () {
      final def = registry.byId('dosis_peso')!;

      // Sin tope, frecuencia default (3): 20 kg * 45 mg/kg/d = 900 mg/d -> 300 mg/toma.
      final sinTope = engine.evaluate(def, {
        'peso': CalculatorInputValue.number(20, unit: 'kg'),
        'dosis_kg': CalculatorInputValue.number(45),
      });
      expect(sinTope.isSuccess, isTrue);
      expect(sinTope.outputByKey('dosis_diaria')!.formattedValue, '900.0');
      expect(sinTope.outputByKey('dosis_toma')!.formattedValue, '300.0');
      expect(
        sinTope.primaryOutput!.interpretation!.severity,
        InterpretationSeverity.normal,
      );

      // Con tope 1500 mg/día: 40 kg * 50 = 2000 -> cap 1500 -> 500 mg/toma.
      final conTope = engine.evaluate(def, {
        'peso': CalculatorInputValue.number(40, unit: 'kg'),
        'dosis_kg': CalculatorInputValue.number(50),
        'frecuencia': CalculatorInputValue.number(3),
        'dosis_maxima': CalculatorInputValue.number(1500),
      });
      expect(conTope.isSuccess, isTrue);
      expect(conTope.outputByKey('dosis_diaria')!.formattedValue, '1500.0');
      expect(conTope.outputByKey('dosis_toma')!.formattedValue, '500.0');
      expect(
        conTope.primaryOutput!.interpretation!.label,
        'Tope máximo diario aplicado',
      );
      expect(
        conTope.primaryOutput!.interpretation!.severity,
        InterpretationSeverity.warning,
      );

      // Equivalencia en libras (44.09245 lb ~= 20 kg).
      final enLibras = engine.evaluate(def, {
        'peso': CalculatorInputValue.number(44.09245, unit: 'lb'),
        'dosis_kg': CalculatorInputValue.number(45),
      });
      expect(enLibras.isSuccess, isTrue);
      expect(enLibras.outputByKey('dosis_diaria')!.formattedValue, '900.0');
    });

    test('rechaza frecuencia inválida (0 tomas/día)', () {
      final def = registry.byId('dosis_peso')!;
      final res = engine.evaluate(def, {
        'peso': CalculatorInputValue.number(20, unit: 'kg'),
        'dosis_kg': CalculatorInputValue.number(45),
        'frecuencia': CalculatorInputValue.number(0),
      });
      expect(res.isSuccess, isFalse);
      expect(res.fieldErrors.single.inputKey, 'frecuencia');
    });
  });

  group('6. Edad Gestacional y FPP (edad_gestacional)', () {
    test('calcula semanas + días, FPP (Naegele +280 d) y clasifica trimestres', () {
      final def = registry.byId('edad_gestacional')!;

      // FUM 2026-01-01, fecha_ref por defecto (now = 2026-06-15): 165 d = 23 sem + 4 d.
      final segundoTrim = engine.evaluate(
        def,
        {'fum': CalculatorInputValue.dateIso('2026-01-01')},
        now: DateTime(2026, 6, 15),
      );
      expect(segundoTrim.isSuccess, isTrue);
      expect(segundoTrim.primaryOutput!.formattedValue, '23 sem + 4 d');
      expect(segundoTrim.outputByKey('fpp')!.formattedValue, '08/10/2026');
      expect(segundoTrim.outputByKey('dias_gestacion')!.formattedValue, '165');
      expect(
        segundoTrim.primaryOutput!.interpretation!.label,
        contains('Segundo trimestre'),
      );

      // Embarazo a término: 2026-01-01 -> 2026-10-01 = 273 días = 39 sem + 0 d.
      final aTermino = engine.evaluate(def, {
        'fum': CalculatorInputValue.dateIso('2026-01-01'),
        'fecha_ref': CalculatorInputValue.dateIso('2026-10-01'),
      });
      expect(aTermino.isSuccess, isTrue);
      expect(aTermino.primaryOutput!.formattedValue, '39 sem + 0 d');
      expect(
        aTermino.primaryOutput!.interpretation!.severity,
        InterpretationSeverity.normal,
      );

      // Año bisiesto (2024): 2024-01-01 -> 2024-03-01 = 60 días = 8 sem + 4 d; FPP 07/10/2024.
      final bisiesto = engine.evaluate(def, {
        'fum': CalculatorInputValue.dateIso('2024-01-01'),
        'fecha_ref': CalculatorInputValue.dateIso('2024-03-01'),
      });
      expect(bisiesto.isSuccess, isTrue);
      expect(bisiesto.primaryOutput!.formattedValue, '8 sem + 4 d');
      expect(bisiesto.outputByKey('fpp')!.formattedValue, '07/10/2024');

      // Fecha de referencia anterior a FUM: emite interpretación warning.
      final invertida = engine.evaluate(def, {
        'fum': CalculatorInputValue.dateIso('2026-06-15'),
        'fecha_ref': CalculatorInputValue.dateIso('2026-06-01'),
      });
      expect(invertida.isSuccess, isTrue);
      expect(
        invertida.primaryOutput!.interpretation!.severity,
        InterpretationSeverity.warning,
      );
    });
  });

  group('7. Sodio Corregido por Glucosa (sodio_corregido)', () {
    test('calcula Katz y Hillier con glucosa en mg/dL y mmol/L', () {
      final def = registry.byId('sodio_corregido')!;

      // Na 130 mEq/L, Glucosa 500 mg/dL -> Katz 136.4 (normal), Hillier 139.6.
      final normo = engine.evaluate(def, {
        'sodio': CalculatorInputValue.number(130, unit: 'mEq/L'),
        'glucosa': CalculatorInputValue.number(500, unit: 'mg/dL'),
      });
      expect(normo.isSuccess, isTrue);
      expect(normo.outputByKey('sodio_katz')!.formattedValue, '136.4');
      expect(normo.outputByKey('sodio_hillier')!.formattedValue, '139.6');
      expect(
        normo.primaryOutput!.interpretation!.severity,
        InterpretationSeverity.normal,
      );

      // Na 125 mmol/L, Glucosa 200 mg/dL -> Katz 126.6 (hiponatremia).
      final hipo = engine.evaluate(def, {
        'sodio': CalculatorInputValue.number(125, unit: 'mmol/L'),
        'glucosa': CalculatorInputValue.number(200, unit: 'mg/dL'),
      });
      expect(hipo.isSuccess, isTrue);
      expect(hipo.outputByKey('sodio_katz')!.formattedValue, '126.6');
      expect(
        hipo.primaryOutput!.interpretation!.severity,
        InterpretationSeverity.warning,
      );

      // Na 142 mEq/L, Glucosa 27.7497 mmol/L (~500 mg/dL) -> Katz 148.4 (hipernatremia).
      final hiper = engine.evaluate(def, {
        'sodio': CalculatorInputValue.number(142, unit: 'mEq/L'),
        'glucosa': CalculatorInputValue.number(500 / 18.0182, unit: 'mmol/L'),
      });
      expect(hiper.isSuccess, isTrue);
      expect(hiper.outputByKey('sodio_katz')!.formattedValue, '148.4');
      expect(
        hiper.primaryOutput!.interpretation!.severity,
        InterpretationSeverity.critical,
      );
    });

    test('rechaza sodio fuera de rango fisiológico', () {
      final def = registry.byId('sodio_corregido')!;
      final res = engine.evaluate(def, {
        'sodio': CalculatorInputValue.number(80, unit: 'mEq/L'),
        'glucosa': CalculatorInputValue.number(200, unit: 'mg/dL'),
      });
      expect(res.isSuccess, isFalse);
      expect(res.fieldErrors.single.inputKey, 'sodio');
      expect(res.fieldErrors.single.code, 'out_of_range');
    });
  });
}
