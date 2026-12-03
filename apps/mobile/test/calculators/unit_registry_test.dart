import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/calculators/units/unit_registry.dart';

void main() {
  final registry = UnitRegistry.instance;

  group('UnitRegistry — dimensiones físicas', () {
    test('convierte masa (kg, g, mg, µg/mcg, lb)', () {
      expect(
        registry.convert(154.3235835, dimension: UnitDimension.mass, from: 'lb', to: 'kg'),
        closeTo(70.0, 1e-5),
      );
      expect(
        registry.convert(500, dimension: UnitDimension.mass, from: 'mg', to: 'g'),
        closeTo(0.5, 1e-12),
      );
      expect(
        registry.convert(1, dimension: UnitDimension.mass, from: 'mg', to: 'mcg'),
        closeTo(1000.0, 1e-9),
      );
    });

    test('convierte longitud (cm, m, in, ft)', () {
      expect(
        registry.convert(170, dimension: UnitDimension.length, from: 'cm', to: 'm'),
        closeTo(1.70, 1e-12),
      );
      expect(
        registry.convert(66.92913386, dimension: UnitDimension.length, from: 'in', to: 'cm'),
        closeTo(170.0, 1e-5),
      );
      expect(
        registry.convert(6, dimension: UnitDimension.length, from: 'ft', to: 'm'),
        closeTo(1.8288, 1e-9),
      );
    });

    test('convierte temperatura con transformación afín exacta (°C, °F, K)', () {
      expect(
        registry.convert(98.6, dimension: UnitDimension.temperature, from: '°F', to: '°C'),
        closeTo(37.0, 1e-10),
      );
      expect(
        registry.convert(37.0, dimension: UnitDimension.temperature, from: 'C', to: 'F'),
        closeTo(98.6, 1e-10),
      );
      expect(
        registry.convert(310.15, dimension: UnitDimension.temperature, from: 'K', to: '°C'),
        closeTo(37.0, 1e-10),
      );
      expect(
        registry.convert(32.0, dimension: UnitDimension.temperature, from: '°F', to: 'K'),
        closeTo(273.15, 1e-10),
      );
    });

    test('convierte volumen, presión y tiempo', () {
      expect(
        registry.convert(500, dimension: UnitDimension.volume, from: 'mL', to: 'L'),
        closeTo(0.5, 1e-12),
      );
      expect(
        registry.convert(120, dimension: UnitDimension.pressure, from: 'mmHg', to: 'kPa'),
        closeTo(15.99868, 1e-4),
      );
      expect(
        registry.convert(2, dimension: UnitDimension.time, from: 'h', to: 'min'),
        closeTo(120.0, 1e-12),
      );
    });
  });

  group('UnitRegistry — dimensiones bioquímicas clínicas', () {
    test('convierte creatinina mg/dL <-> µmol/L (y alias umol/L)', () {
      expect(
        registry.convert(88.42, dimension: UnitDimension.creatinine, from: 'µmol/L', to: 'mg/dL'),
        closeTo(1.0, 1e-9),
      );
      expect(
        registry.convert(1.2, dimension: UnitDimension.creatinine, from: 'mg/dL', to: 'umol/L'),
        closeTo(106.104, 1e-6),
      );
    });

    test('convierte glucosa mg/dL <-> mmol/L', () {
      expect(
        registry.convert(10.0, dimension: UnitDimension.glucose, from: 'mmol/L', to: 'mg/dL'),
        closeTo(180.182, 1e-6),
      );
      expect(
        registry.convert(90.091, dimension: UnitDimension.glucose, from: 'mg/dL', to: 'mmol/L'),
        closeTo(5.0, 1e-6),
      );
    });

    test('convierte electrolitos, calcio, bilirrubina, hemoglobina y BUN', () {
      expect(
        registry.convert(140, dimension: UnitDimension.electrolyte, from: 'mmol/L', to: 'mEq/L'),
        140.0,
      );
      expect(
        registry.convert(2.5, dimension: UnitDimension.calcium, from: 'mmol/L', to: 'mg/dL'),
        closeTo(10.02, 1e-6),
      );
      expect(
        registry.convert(1.0, dimension: UnitDimension.bilirubin, from: 'mg/dL', to: 'µmol/L'),
        closeTo(17.104, 1e-6),
      );
      expect(
        registry.convert(14.0, dimension: UnitDimension.hemoglobin, from: 'g/dL', to: 'g/L'),
        closeTo(140.0, 1e-9),
      );
      expect(
        registry.convert(5.0, dimension: UnitDimension.ureaBun, from: 'mmol/L', to: 'mg/dL'),
        closeTo(14.005, 1e-6),
      );
    });

    test('rechaza unidades incompatibles con la dimensión', () {
      expect(
        () => registry.convert(100, dimension: UnitDimension.glucose, from: 'µmol/L', to: 'mg/dL'),
        throwsA(
          isA<UnitConversionError>()
              .having((e) => e.code, 'code', 'unknown_unit'),
        ),
      );
      expect(
        () => registry.convert(double.nan, dimension: UnitDimension.mass, from: 'kg', to: 'lb'),
        throwsA(
          isA<UnitConversionError>()
              .having((e) => e.code, 'code', 'non_finite_value'),
        ),
      );
    });
  });

  group('UnitRegistry — unidades personalizadas inline (custom_units)', () {
    const customUnits = [
      // 1 gota/min (macrogotero 20 gotas/mL) = 3 mL/h
      CustomUnitSpec(
        symbol: 'gotas/min',
        label: 'Macrogotas/min',
        toCanonicalFactor: 3.0,
      ),
      // 1 microgota/min (60 microgotas/mL) = 1 mL/h
      CustomUnitSpec(
        symbol: 'microgotas/min',
        label: 'Microgotas/min',
        toCanonicalFactor: 1.0,
      ),
    ];

    test('convierte entre unidad canónica y unidades custom con round-trip JSON', () {
      expect(
        registry.convertCustom(
          20,
          canonicalUnit: 'mL/h',
          customUnits: customUnits,
          from: 'gotas/min',
          to: 'mL/h',
        ),
        closeTo(60.0, 1e-12),
      );
      expect(
        registry.convertCustom(
          60,
          canonicalUnit: 'mL/h',
          customUnits: customUnits,
          from: 'mL/h',
          to: 'gotas/min',
        ),
        closeTo(20.0, 1e-12),
      );

      final parsed = CustomUnitSpec.fromJson(customUnits.first.toJson());
      expect(parsed, equals(customUnits.first));
    });

    test('rechaza custom unit no declarada o factor 0', () {
      expect(
        () => registry.convertCustom(
          10,
          canonicalUnit: 'mL/h',
          customUnits: customUnits,
          from: 'desconocida',
          to: 'mL/h',
        ),
        throwsA(isA<UnitConversionError>()),
      );
      expect(
        () => CustomUnitSpec.fromJson({'symbol': 'x', 'factor': 0}),
        throwsFormatException,
      );
    });
  });
}
