import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/calculators/rounding/rounding_policy.dart';

void main() {
  group('RoundingPolicy — modos de redondeo deterministas', () {
    test('halfUp compensa artefactos IEEE-754 y redondea mitades hacia afuera de 0', () {
      const p2 = RoundingPolicy(decimals: 2, mode: RoundingMode.halfUp);
      expect(p2.apply(1.005).roundedValue, 1.01);
      expect(p2.apply(1.005).formatted, '1.01');
      expect(p2.apply(2.675).roundedValue, 2.68);
      expect(p2.apply(2.675).formatted, '2.68');
      expect(p2.apply(1.004999).roundedValue, 1.00);

      const p0 = RoundingPolicy(decimals: 0, mode: RoundingMode.halfUp);
      expect(p0.round(2.5), 3.0);
      expect(p0.round(3.5), 4.0);
      expect(p0.round(-2.5), -3.0);
    });

    test('halfEven redondea mitades al dígito par más cercano', () {
      const p0 = RoundingPolicy(decimals: 0, mode: RoundingMode.halfEven);
      expect(p0.round(2.5), 2.0);
      expect(p0.round(3.5), 4.0);
      expect(p0.round(-2.5), -2.0);
      expect(p0.round(-3.5), -4.0);

      const p2 = RoundingPolicy(decimals: 2, mode: RoundingMode.halfEven);
      expect(p2.apply(1.005).formatted, '1.00');
      expect(p2.apply(1.015).formatted, '1.02');
    });

    test('floor, ceil y truncate manejan signos y ruido de coma flotante', () {
      const pFloor = RoundingPolicy(decimals: 1, mode: RoundingMode.floor);
      expect(pFloor.round(2.39), 2.3);
      expect(pFloor.round(-2.31), -2.4);
      // 0.3 / 0.1 == 2.9999999999999996 en IEEE-754 -> floor exacto es 3.0
      expect(const RoundingPolicy(decimals: 0, mode: RoundingMode.floor).round(0.3 / 0.1), 3.0);

      const pCeil = RoundingPolicy(decimals: 1, mode: RoundingMode.ceil);
      expect(pCeil.round(2.31), 2.4);
      expect(pCeil.round(-2.39), -2.3);

      const pTrunc = RoundingPolicy(decimals: 1, mode: RoundingMode.truncate);
      expect(pTrunc.round(2.39), 2.3);
      expect(pTrunc.round(-2.39), -2.3);
    });

    test('normaliza -0.0 a 0.0 y soporta stripTrailingZeros', () {
      const p1 = RoundingPolicy(decimals: 1);
      expect(p1.apply(-0.01).formatted, '0.0');
      expect(p1.apply(-0.01).roundedValue.isNegative, isFalse);

      const strip = RoundingPolicy(decimals: 3, stripTrailingZeros: true);
      expect(strip.apply(24.500).formatted, '24.5');
      expect(strip.apply(24.000).formatted, '24');
      expect(strip.apply(24.125).formatted, '24.125');
    });

    test('serialización JSON round-trip y validación de límites', () {
      const policy = RoundingPolicy(
        decimals: 1,
        mode: RoundingMode.halfEven,
        stripTrailingZeros: true,
      );
      expect(RoundingPolicy.fromJson(policy.toJson()), equals(policy));
      expect(
        () => RoundingPolicy.fromJson({'decimals': 9}),
        throwsFormatException,
      );
      expect(
        () => RoundingPolicy.fromJson({'mode': 'unknown'}),
        throwsFormatException,
      );
      expect(() => policy.round(double.nan), throwsArgumentError);
    });
  });
}
