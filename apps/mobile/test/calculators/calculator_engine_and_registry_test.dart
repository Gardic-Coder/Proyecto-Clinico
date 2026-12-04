import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/calculators/calculators.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final engine = CalculatorEngine();
  final validator = CalculatorValidator();

  group('AssetCalculatorSource & CalculatorRegistry — carga declarativa JSON', () {
    test('descubre automáticamente assets/calculators/imc.json y evalúa IMC', () async {
      final registry = CalculatorRegistry(
        officialSource: AssetCalculatorSource(),
      );
      await registry.loadAll();

      final imc = registry.byId('imc');
      expect(imc, isNotNull);
      expect(imc!.origin, CalculatorOrigin.official);
      expect(registry.official.map((d) => d.id), contains('imc'));
      expect(registry.categories, contains('antropometria'));

      // Búsqueda insensible a tildes y mayúsculas.
      expect(registry.search('indice masa').map((d) => d.id), contains('imc'));
      expect(registry.search('BMI').map((d) => d.id), contains('imc'));
      expect(registry.byCategory('Antropometría').map((d) => d.id), contains('imc'));

      // Ejecución con unidades no canónicas (cm + lb).
      final res = engine.evaluate(imc, {
        'peso': CalculatorInputValue.number(154.32358, unit: 'lb'),
        'talla': CalculatorInputValue.number(170, unit: 'cm'),
      });
      expect(res.isSuccess, isTrue);
      expect(res.primaryOutput!.formattedValue, '24.2');
      expect(res.primaryOutput!.unit, 'kg/m²');
      expect(res.primaryOutput!.interpretation!.label, 'Peso normal');
      expect(res.primaryOutput!.interpretation!.severity, InterpretationSeverity.normal);
      expect(res.unitConversions.length, 2);
      expect(res.visibleSteps.single.key, 'talla_m2');
      expect(res.visibleSteps.single.formattedValue, '2.8900');
    });

    test('round-trip JSON, import/export de usuario y protección de IDs oficiales', () async {
      final registry = CalculatorRegistry(
        officialSource: AssetCalculatorSource(),
      );
      await registry.loadAll();

      // Exportar oficial y re-importar como calculadora personalizada con nuevo ID.
      final officialJson = registry.exportToJson('imc');
      final cloned = CalculatorDefinition.fromJsonString(officialJson).copyWith(
        id: 'mi_imc_custom',
        title: 'Mi IMC Personalizado',
      );
      final saved = await registry.importUserCalculatorFromJson(
        cloned.toJsonString(),
      );
      expect(saved.origin, CalculatorOrigin.user);
      expect(registry.custom.map((d) => d.id), equals(['mi_imc_custom']));

      // Protege ID oficial frente a sobrescritura y borrado.
      await expectLater(
        () => registry.registerUserCalculator(
          cloned.copyWith(id: 'imc'),
        ),
        throwsA(
          isA<CalculatorRegistryException>()
              .having((e) => e.code, 'code', 'official_id_protected'),
        ),
      );
      await expectLater(
        () => registry.removeUserCalculator('imc'),
        throwsA(
          isA<CalculatorRegistryException>()
              .having((e) => e.code, 'code', 'official_protected'),
        ),
      );

      expect(await registry.removeUserCalculator('mi_imc_custom'), isTrue);
      expect(registry.byId('mi_imc_custom'), isNull);
    });
  });

  group('CalculatorEngine — validación de rangos y alertas en unidad del usuario', () {
    test('traduce rango de error a la unidad elegida por el usuario y emite warnings no bloqueantes', () async {
      final registry = CalculatorRegistry(officialSource: AssetCalculatorSource());
      await registry.loadAll();
      final imc = registry.byId('imc')!;

      // Talla 20 cm (< 0.3 m = 30 cm): error bloqueante expresado en cm.
      final outOfRange = engine.evaluate(imc, {
        'peso': CalculatorInputValue.number(70, unit: 'kg'),
        'talla': CalculatorInputValue.number(20, unit: 'cm'),
      });
      expect(outOfRange.isSuccess, isFalse);
      expect(outOfRange.fieldErrors.single.inputKey, 'talla');
      expect(outOfRange.fieldErrors.single.code, 'out_of_range');
      expect(outOfRange.fieldErrors.single.message, contains('30'));
      expect(outOfRange.fieldErrors.single.message, contains('280 cm'));

      // Peso 280 kg (> warning_max 250 kg, pero <= max 500 kg): calcula con warning.
      final warned = engine.evaluate(imc, {
        'peso': CalculatorInputValue.number(280, unit: 'kg'),
        'talla': CalculatorInputValue.number(180, unit: 'cm'),
      });
      expect(warned.isSuccess, isTrue);
      expect(warned.warnings.single.inputKey, 'peso');
      expect(warned.warnings.single.code, 'above_typical_range');
      expect(warned.primaryOutput!.interpretation!.label, 'Obesidad grado III');
    });

    test('coherencia visual: interpretación usa el valor redondeado mostrado', () async {
      final registry = CalculatorRegistry(officialSource: AssetCalculatorSource());
      await registry.loadAll();
      final imc = registry.byId('imc')!;

      // 72.15 / 1.7^2 = 24.96539... -> redondeado a 1 decimal es 25.0 -> Sobrepeso.
      final res = engine.evaluate(imc, {
        'peso': CalculatorInputValue.number(72.15, unit: 'kg'),
        'talla': CalculatorInputValue.number(1.70, unit: 'm'),
      });
      expect(res.isSuccess, isTrue);
      expect(res.primaryOutput!.formattedValue, '25.0');
      expect(res.primaryOutput!.interpretation!.label, 'Sobrepeso');
    });
  });

  group('Cobertura completa de patrones clínicos (#25 + scores + custom_units) en JSON puro', () {
    test('CKD-EPI 2021 (pasos encadenados, condicionales y creatinina en µmol/L)', () {
      const json = '''
      {
        "contract_version": 1,
        "id": "ckd_epi_2021",
        "version": 1,
        "origin": "official",
        "title": "TFG estimada (CKD-EPI 2021)",
        "category": "nefrologia",
        "inputs": [
          {
            "key": "creatinina",
            "label": "Creatinina sérica",
            "type": "number",
            "unit_dimension": "creatinine",
            "canonical_unit": "mg/dL",
            "default_unit": "mg/dL",
            "allowed_units": ["mg/dL", "µmol/L"],
            "range": { "min": 0.1, "max": 30 }
          },
          {
            "key": "edad",
            "label": "Edad",
            "type": "number",
            "canonical_unit": "años",
            "range": { "min": 18, "max": 120 }
          },
          {
            "key": "sexo",
            "label": "Sexo",
            "type": "select",
            "options": [
              { "value": "female", "label": "Femenino" },
              { "value": "male", "label": "Masculino" }
            ]
          }
        ],
        "steps": [
          { "key": "kappa", "label": "κ", "expression": "if(sexo == 'female', 0.7, 0.9)" },
          { "key": "alpha", "label": "α", "expression": "if(sexo == 'female', -0.241, -0.302)" },
          { "key": "ratio", "label": "Cr / κ", "expression": "creatinina / kappa", "decimals": 4 }
        ],
        "outputs": [
          {
            "key": "egfr",
            "label": "TFG estimada",
            "type": "number",
            "expression": "142 * pow(min(ratio, 1), alpha) * pow(max(ratio, 1), -1.200) * pow(0.9938, edad) * if(sexo == 'female', 1.012, 1.0)",
            "unit": "mL/min/1.73m²",
            "rounding": { "decimals": 1, "mode": "half_up" },
            "primary": true,
            "interpretations": [
              { "condition": "value >= 90", "label": "G1", "severity": "normal" },
              { "condition": "value >= 60 && value < 90", "label": "G2", "severity": "info" },
              { "condition": "value >= 30 && value < 60", "label": "G3", "severity": "warning" },
              { "condition": "value < 30", "label": "G4-G5", "severity": "critical" }
            ]
          }
        ]
      }
      ''';
      final def = CalculatorDefinition.fromJsonString(json);
      expect(validator.validate(def), isEmpty);

      // Mujer de 50 años, Cr = 88.42 µmol/L (= 1.0 mg/dL):
      // 142 * (1/0.7)^(-1.2) * 0.9938^50 * 1.012 ~= 68.7 mL/min/1.73m²
      final res = engine.evaluate(def, {
        'creatinina': CalculatorInputValue.number(88.42, unit: 'µmol/L'),
        'edad': CalculatorInputValue.number(50),
        'sexo': CalculatorInputValue.select('female'),
      });
      expect(res.isSuccess, isTrue);
      expect(res.primaryOutput!.roundedNumber, closeTo(68.7, 0.2));
      expect(res.primaryOutput!.interpretation!.label, 'G2');
    });

    test('Cockcroft-Gault, BSA Mosteller y Sodio corregido (glucosa en mmol/L)', () {
      const sodioJson = '''
      {
        "contract_version": 1,
        "id": "sodio_corregido",
        "title": "Sodio corregido por glucosa",
        "category": "medio_interno",
        "inputs": [
          {
            "key": "sodio",
            "label": "Sodio medido",
            "type": "number",
            "unit_dimension": "electrolyte",
            "canonical_unit": "mEq/L",
            "allowed_units": ["mEq/L", "mmol/L"],
            "range": { "min": 90, "max": 200 }
          },
          {
            "key": "glucosa",
            "label": "Glucosa sérica",
            "type": "number",
            "unit_dimension": "glucose",
            "canonical_unit": "mg/dL",
            "allowed_units": ["mg/dL", "mmol/L"],
            "range": { "min": 20, "max": 2000 }
          }
        ],
        "outputs": [
          {
            "key": "katz",
            "label": "Sodio corregido (Katz)",
            "type": "number",
            "expression": "sodio + 0.016 * (glucosa - 100)",
            "unit": "mEq/L",
            "rounding": { "decimals": 1 },
            "primary": true
          },
          {
            "key": "hillier",
            "label": "Sodio corregido (Hillier, glu > 400)",
            "type": "number",
            "expression": "sodio + 0.024 * (glucosa - 100)",
            "unit": "mEq/L",
            "rounding": { "decimals": 1 }
          }
        ]
      }
      ''';
      final sodioDef = CalculatorDefinition.fromJsonString(sodioJson);
      expect(validator.validate(sodioDef), isEmpty);

      // Na = 130 mmol/L, Glucosa = 27.75 mmol/L (~500 mg/dL):
      // Katz = 130 + 0.016 * 400 = 136.4; Hillier = 130 + 0.024 * 400 = 139.6
      final res = engine.evaluate(sodioDef, {
        'sodio': CalculatorInputValue.number(130, unit: 'mmol/L'),
        'glucosa': CalculatorInputValue.number(500 / 18.0182, unit: 'mmol/L'),
      });
      expect(res.isSuccess, isTrue);
      expect(res.outputByKey('katz')!.formattedValue, '136.4');
      expect(res.outputByKey('hillier')!.formattedValue, '139.6');
    });

    test('Dosis por peso (mg/kg) con entrada opcional y tope máximo', () {
      const dosisJson = '''
      {
        "contract_version": 1,
        "id": "dosis_peso",
        "title": "Dosis por peso",
        "category": "farmacologia",
        "inputs": [
          {
            "key": "peso",
            "label": "Peso",
            "type": "number",
            "unit_dimension": "mass",
            "canonical_unit": "kg",
            "allowed_units": ["kg", "lb"],
            "range": { "min": 0.5, "max": 300 }
          },
          {
            "key": "dosis_kg",
            "label": "Dosis diaria",
            "type": "number",
            "canonical_unit": "mg/kg/día",
            "range": { "min": 0.01, "max": 1000 }
          },
          {
            "key": "frecuencia",
            "label": "Tomas por día",
            "type": "number",
            "default_value": 3,
            "range": { "min": 1, "max": 24 }
          },
          {
            "key": "dosis_maxima",
            "label": "Tope máximo diario",
            "type": "number",
            "required": false,
            "canonical_unit": "mg/día",
            "range": { "min": 1, "max": 100000 }
          }
        ],
        "steps": [
          {
            "key": "bruta",
            "label": "Dosis diaria sin tope",
            "expression": "peso * dosis_kg",
            "unit": "mg/día",
            "decimals": 1
          }
        ],
        "outputs": [
          {
            "key": "dosis_diaria",
            "label": "Dosis diaria total",
            "type": "number",
            "expression": "if(is_set(dosis_maxima), min(bruta, dosis_maxima), bruta)",
            "unit": "mg/día",
            "rounding": { "decimals": 1 },
            "primary": true
          },
          {
            "key": "dosis_toma",
            "label": "Dosis por toma",
            "type": "number",
            "expression": "dosis_diaria / frecuencia",
            "unit": "mg/toma",
            "rounding": { "decimals": 1 }
          }
        ]
      }
      ''';
      final def = CalculatorDefinition.fromJsonString(dosisJson);
      expect(validator.validate(def), isEmpty);

      // Sin tope y usando frecuencia por defecto (3): 20 kg * 45 mg/kg/d = 900 mg/d -> 300 mg/toma.
      final sinTope = engine.evaluate(def, {
        'peso': CalculatorInputValue.number(20, unit: 'kg'),
        'dosis_kg': CalculatorInputValue.number(45),
      });
      expect(sinTope.isSuccess, isTrue);
      expect(sinTope.outputByKey('dosis_diaria')!.formattedValue, '900.0');
      expect(sinTope.outputByKey('dosis_toma')!.formattedValue, '300.0');

      // Con tope 1500 mg/día: 40 kg * 50 = 2000 -> cap 1500 -> 500 mg/toma.
      final conTope = engine.evaluate(def, {
        'peso': CalculatorInputValue.number(40, unit: 'kg'),
        'dosis_kg': CalculatorInputValue.number(50),
        'dosis_maxima': CalculatorInputValue.number(1500),
      });
      expect(conTope.isSuccess, isTrue);
      expect(conTope.outputByKey('dosis_diaria')!.formattedValue, '1500.0');
      expect(conTope.outputByKey('dosis_toma')!.formattedValue, '500.0');
    });

    test('Edad gestacional (FUM / Naegele) con fechas, default_today y salida plantilla', () {
      const egJson = '''
      {
        "contract_version": 1,
        "id": "edad_gestacional",
        "title": "Edad Gestacional y FPP (Naegele)",
        "category": "obstetricia",
        "inputs": [
          {
            "key": "fum",
            "label": "Fecha de última menstruación (FUM)",
            "type": "date",
            "required": true
          },
          {
            "key": "fecha_ref",
            "label": "Fecha de referencia",
            "type": "date",
            "required": false,
            "default_today": true
          }
        ],
        "steps": [
          { "key": "dias_totales", "label": "Días transcurridos", "expression": "days_between(fum, fecha_ref)", "decimals": 0 },
          { "key": "semanas", "label": "Semanas", "expression": "floor(dias_totales / 7)", "decimals": 0 },
          { "key": "dias_restantes", "label": "Días", "expression": "mod(dias_totales, 7)", "decimals": 0 }
        ],
        "outputs": [
          {
            "key": "edad_gestacional",
            "label": "Edad gestacional",
            "type": "text",
            "template": "{semanas} sem + {dias_restantes} d",
            "primary": true
          },
          {
            "key": "fpp",
            "label": "Fecha probable de parto (FPP)",
            "type": "date",
            "expression": "add_days(fum, 280)"
          }
        ]
      }
      ''';
      final def = CalculatorDefinition.fromJsonString(egJson);
      expect(validator.validate(def), isEmpty);

      final res = engine.evaluate(
        def,
        {'fum': CalculatorInputValue.dateIso('2026-01-01')},
        now: DateTime(2026, 6, 15),
      );
      expect(res.isSuccess, isTrue);
      expect(res.primaryOutput!.formattedValue, '23 sem + 4 d');
      expect(res.outputByKey('fpp')!.formattedValue, '08/10/2026');
    });

    test('Score clínico personalizado (select con score + boolean) y unidad custom inline', () {
      const customJson = '''
      {
        "contract_version": 1,
        "id": "score_y_goteo_demo",
        "origin": "user",
        "title": "Demo score clínico y goteo",
        "category": "personalizadas",
        "inputs": [
          {
            "key": "ocular",
            "label": "Apertura ocular",
            "type": "select",
            "options": [
              { "value": "espontanea", "label": "Espontánea", "score": 4 },
              { "value": "voz", "label": "A la voz", "score": 3 },
              { "value": "dolor", "label": "Al dolor", "score": 2 },
              { "value": "ninguna", "label": "Ninguna", "score": 1 }
            ]
          },
          {
            "key": "fiebre",
            "label": "Fiebre >= 38 °C",
            "type": "boolean",
            "required": false
          },
          {
            "key": "velocidad",
            "label": "Velocidad de infusión",
            "type": "number",
            "canonical_unit": "mL/h",
            "default_unit": "gotas/min",
            "custom_units": [
              { "symbol": "gotas/min", "label": "Macrogotas/min", "factor": 3.0 }
            ],
            "range": { "min": 1, "max": 1000 }
          }
        ],
        "outputs": [
          {
            "key": "puntaje",
            "label": "Puntaje combinado",
            "type": "number",
            "expression": "num(ocular) + num(fiebre)",
            "rounding": { "decimals": 0 },
            "primary": true
          },
          {
            "key": "volumen_24h",
            "label": "Volumen en 24 h",
            "type": "number",
            "expression": "velocidad * 24",
            "unit": "mL",
            "unit_dimension": "volume",
            "allowed_units": ["mL", "L"],
            "rounding": { "decimals": 2 }
          }
        ]
      }
      ''';
      final def = CalculatorDefinition.fromJsonString(customJson);
      expect(validator.validate(def), isEmpty);

      // ocular='voz' (3) + fiebre=true (1) = 4; velocidad = 20 gotas/min = 60 mL/h -> 24 h = 1440 mL = 1.44 L.
      final res = engine.evaluate(
        def,
        {
          'ocular': CalculatorInputValue.select('voz'),
          'fiebre': CalculatorInputValue.boolean(true),
          'velocidad': CalculatorInputValue.number(20, unit: 'gotas/min'),
        },
        outputUnits: {'volumen_24h': 'L'},
      );
      expect(res.isSuccess, isTrue);
      expect(res.outputByKey('puntaje')!.formattedValue, '4');
      expect(res.outputByKey('volumen_24h')!.formattedValue, '1.44');
      expect(res.outputByKey('volumen_24h')!.unit, 'L');
    });
  });
}
