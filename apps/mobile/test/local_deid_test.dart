import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/ai/local_deid.dart';

void main() {
  test('oculta cédula dictada dígito a dígito, en pares, en tríos y en millones', () {
    final cases = [
      ('Mi cédula es 2 5 3 4 0 1 2 8.', '2 5 3 4 0 1 2 8'),
      ('Mi cédula es 25 34 01 28.', '25 34 01 28'),
      ('Cédula 25, 340, 128.', '25, 340, 128'),
      (
        'Mi cédula es veinticinco millones trescientos cuarenta mil ciento veintiocho.',
        'veinticinco millones trescientos cuarenta mil ciento veintiocho',
      ),
      (
        'Documento dos cinco tres cuatro cero uno dos ocho.',
        'dos cinco tres cuatro cero uno dos ocho',
      ),
      ('Mi cédula es 25 millones 340 mil 128.', '25 millones 340 mil 128'),
    ];

    for (final (text, secret) in cases) {
      final res = LocalDeid.scan(text);
      expect(res.text.contains(secret), isFalse, reason: 'Quedó $secret en ${res.text}');
      expect(res.entities.any((e) => e.type == 'CEDULA'), isTrue);
    }
  });

  test('oculta teléfonos dictados en distintos formatos', () {
    final cases = [
      ('Mi teléfono es 0 4 1 4 2 3 4 5 6 7 8.', '0 4 1 4 2 3 4 5 6 7 8'),
      ('Contacto 0414 23 45 678.', '0414 23 45 678'),
      ('Llámame al 0424, 12, 34, 567.', '0424, 12, 34, 567'),
      (
        'Teléfono cero cuatro catorce dos tres cuatro cinco seis siete ocho.',
        'cero cuatro catorce dos tres cuatro cinco seis siete ocho',
      ),
    ];

    for (final (text, secret) in cases) {
      final res = LocalDeid.scan(text);
      expect(res.text.contains(secret), isFalse, reason: 'Quedó $secret en ${res.text}');
      expect(res.entities.any((e) => e.type == 'TELEFONO'), isTrue);
    }
  });

  test('no oculta verbos comunes ni valores clínicos', () {
    const text =
        'Voy a tomar losartán 50 mg cada 12 horas. Hemoglobina 12.5 g/dL, plaquetas 250000.';
    final res = LocalDeid.scan(text);
    expect(res.text, text);
    expect(res.entities, isEmpty);
  });
}

