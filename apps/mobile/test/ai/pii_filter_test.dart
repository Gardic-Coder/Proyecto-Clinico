import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/ai/pii_filter.dart';
import 'package:mednexo/patients/models/patient.dart';

final _patient = Patient(
  id: 'p1',
  displayName: 'María José Núñez',
  firstNames: 'María José',
  lastNames: 'Núñez',
  documentNumber: 'V-12345678',
  phone: '0414-555-0101',
  email: 'maria.nunez@example.com',
  address: 'Av. Libertador, edificio Sol, apto 4B',
  createdAt: DateTime.utc(2026, 12, 1),
  updatedAt: DateTime.utc(2026, 12, 1),
);

void main() {
  group('PiiFilter capa 1 + capa 2 (#210)', () {
    test('redacta datos del paciente activo y deterministas', () {
      final filter = PiiFilter();
      const text =
          'Paciente María José Núñez, cédula V-12345678, teléfono '
          '0414-555-0101, correo maria.nunez@example.com, dirección '
          'Av. Libertador, edificio Sol, apto 4B. Fecha 12/12/2025.';

      final result = filter.redact(text, patient: _patient);

      expect(result.text, contains('[PACIENTE_1]'));
      expect(result.text, contains('[DOC_1]'));
      expect(result.text, contains('[TEL_1]'));
      expect(result.text, contains('[EMAIL_1]'));
      expect(result.text, contains('[DIRECCION_1]'));
      expect(result.text, contains('[FECHA_'));
      expect(result.text, isNot(contains('María José')));
      expect(result.text, isNot(contains('12345678')));
      expect(result.text, isNot(contains('0414-555-0101')));
      expect(result.text, isNot(contains('maria.nunez@example.com')));
      expect(result.mapping.values, contains('V-12345678'));

      // El mapping en RAM permite restaurar el texto exacto.
      expect(result.restore(result.text), text);
    });

    test('el matching de paciente es fuzzy sin tildes ni mayúsculas', () {
      final filter = PiiFilter();
      const text = 'La paciente maria jose nunez refiere dolor.';

      final result = filter.redact(text, patient: _patient);

      expect(result.text, startsWith('La paciente [PACIENTE_1] refiere'));
      expect(result.text, isNot(contains('maria jose')));
    });

    test('los tokens son estables para el mismo texto y paciente', () {
      final filter = PiiFilter();
      const text = 'María Núñez con cédula V-12345678 y correo '
          'maria.nunez@example.com';

      final first = filter.redact(text, patient: _patient);
      final second = filter.redact(text, patient: _patient);

      expect(first.text, second.text);
      expect(first.mapping, second.mapping);
    });

    test('la capa 2 redacta sin paciente: email, RIF, historia y fechas', () {
      final filter = PiiFilter();
      const text = 'RIF J-12345678-9, HC-998877, correo test@correo.com, '
          'fecha 2025-12-31 y teléfono 04125550101.';

      final result = filter.redact(text);

      expect(result.text, contains('[DOC_'));
      expect(result.text, contains('[EMAIL_'));
      expect(result.text, contains('[FECHA_'));
      expect(result.text, contains('[TEL_'));
      expect(result.text, isNot(contains('J-12345678-9')));
      expect(result.text, isNot(contains('2025-12-31')));
    });

    test('no redacta texto clínico sin identificadores', () {
      final filter = PiiFilter();
      const text = 'Hemoglobina 12.5 g/dL y glicemia 92 mg/dL.';

      final result = filter.redact(text);

      expect(result.text, text);
      expect(result.mapping, isEmpty);
    });

    test('falla cerrado si una capa lanza', () {
      final filter = PiiFilter(
        spanDetector: (_) => throw StateError('capa 2 rota'),
      );

      expect(
        () => filter.redact('texto con cédula V-12345678'),
        throwsA(isA<PiiFilterException>()),
      );
    });

  });

  group('PiiGateway (#210)', () {
    test('envía solo el texto redactado y devuelve el mapping en RAM',
        () async {
      final gateway = PiiGateway();
      String? sent;

      final result = await gateway.send<String>(
        text: 'Paciente María José Núñez con cédula V-12345678.',
        patient: _patient,
        remote: (redacted) async {
          sent = redacted;
          return 'ok';
        },
      );

      expect(result.response, 'ok');
      expect(sent, isNotNull);
      expect(sent, isNot(contains('María José')));
      expect(sent, isNot(contains('V-12345678')));
      expect(result.redaction.mapping, isNotEmpty);
    });

    test('bloquea la llamada remota si el filtro falla', () async {
      final gateway = PiiGateway(
        filter: PiiFilter(
          spanDetector: (_) => throw StateError('fallo de capa'),
        ),
      );
      var called = false;

      await expectLater(
        gateway.send<void>(
          text: 'cédula V-12345678',
          remote: (_) async => called = true,
        ),
        throwsA(isA<PiiFilterException>()),
      );
      expect(called, isFalse);
    });
  });
  group('Corpus de anonimización (#214)', () {
    test('0 fugas sobre una muestra de fixtures de narrativa', () {
      final dir = Directory('../../bench/fixtures/deid');
      if (!dir.existsSync()) return;
      final files = dir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.json'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
      final filter = PiiFilter();

      for (final file in files.take(100)) {
        final data = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
        final text = data['text'] as String;
        final spans = (data['spans'] as List).cast<Map<String, dynamic>>();
        final person = spans.firstWhere(
          (s) => s['type'] == 'PERSON',
          orElse: () => const {},
        );
        final name = person['value'] as String?;
        final patient = name == null
            ? null
            : Patient(
                id: 'corpus',
                displayName: name,
                createdAt: DateTime.utc(2026, 1, 1),
                updatedAt: DateTime.utc(2026, 1, 1),
              );

        final result = filter.redact(text, patient: patient);
        for (final span in spans) {
          final value = (span['value'] as String).trim();
          if (value.length < 3) continue;
          expect(
            result.text.toLowerCase(),
            isNot(contains(value.toLowerCase())),
            reason: '${file.path}: fuga de ${span['type']} "$value"',
          );
        }
      }
    });
  });

}
