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

  test('oculta teléfonos dictados sin confundirlos con cédula', () {
    final cases = [
      ('Mi teléfono es 0 4 1 4 2 3 4 5 6 7 8.', '0 4 1 4 2 3 4 5 6 7 8'),
      ('Contacto 0414 23 45 678.', '0414 23 45 678'),
      ('Llámame al 0424, 12, 34, 567.', '0424, 12, 34, 567'),
      (
        'Teléfono cero cuatro catorce dos tres cuatro cinco seis siete ocho.',
        'cero cuatro catorce dos tres cuatro cinco seis siete ocho',
      ),
      (
        'Mi cédula es 25.340.128 y mi teléfono es 234 56 78.',
        '234 56 78',
      ),
    ];

    for (final (text, secret) in cases) {
      final res = LocalDeid.scan(text);
      expect(res.text.contains(secret), isFalse, reason: 'Quedó $secret en ${res.text}');
      expect(res.entities.any((e) => e.type == 'TELEFONO'), isTrue);
    }
  });

  test('detecta nombres con "yo soy" y "mi nombre es" sin falsos positivos en minúsculas', () {
    final r1 = LocalDeid.scan('Hola, yo soy Juan Marcos y vengo a consulta.');
    expect(r1.text.contains('Juan Marcos'), isFalse);
    expect(r1.entities.any((e) => e.type == 'PERSON'), isTrue);

    final r2 = LocalDeid.scan('Mi nombre es difícil de pronunciar.');
    expect(r2.text, 'Mi nombre es difícil de pronunciar.');
    expect(r2.entities, isEmpty);

    final r3 = LocalDeid.scan('Yo soy hipertenso y tomo losartán.');
    expect(r3.text, 'Yo soy hipertenso y tomo losartán.');
    expect(r3.entities, isEmpty);
  });

  test('no oculta tablas OCR de laboratorio ni valores de hematíes como cédula', () {
    const text =
        'Voy a tomar losartán 50 mg cada 12 horas.\n'
        'Hemoglobina  12.5  g/dL  12.0 - 16.0\n'
        'Hematíes  4.500.000  /mm3  4.200.000 - 5.400.000\n'
        'Leucocitos  7.800  4.000 - 11.000\n'
        'Plaquetas 250000.';
    final res = LocalDeid.scan(text);
    expect(res.text, text);
    expect(res.entities, isEmpty);
  });
}
