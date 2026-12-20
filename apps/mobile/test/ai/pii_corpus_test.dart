import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/ai/pii_filter.dart';
import 'package:mednexo/patients/models/patient.dart';

/// Corpus adversarial de PII (#214).
///
/// Los fixtures viven en `bench/fixtures` y se regeneran con
/// `python3 bench/gen_phi.py`. El test es determinista: si cambia el filtro o el
/// corpus, falla cuando aparece una fuga o baja el recall.
void main() {
  final root = _repoRoot();
  final positives = _loadCorpus(Directory('${root.path}/bench/fixtures/deid'));
  final adversarial = _loadCorpus(
    Directory('${root.path}/bench/fixtures/deid_hard'),
  );
  final negatives = _loadCorpus(
    Directory('${root.path}/bench/fixtures/deid_negative'),
  );
  final all = <_CorpusCase>[...positives, ...adversarial];

  group('Corpus PII (#214)', () {
    test('el corpus es versionado, reproducible y supera 500 casos', () {
      expect(positives.length, greaterThanOrEqualTo(500));
      expect(negatives.length, greaterThanOrEqualTo(40));
      expect(adversarial.length, greaterThanOrEqualTo(30));

      final byKind = <String, int>{};
      for (final c in positives) {
        byKind[c.kind] = (byKind[c.kind] ?? 0) + 1;
      }
      for (final slice in ['narrative', 'table', 'dictation', 'ocr_text']) {
        expect(
          byKind[slice] ?? 0,
          greaterThanOrEqualTo(40),
          reason: 'slice $slice insuficiente: $byKind',
        );
      }
      expect(
        positives.where((c) => c.spans.isNotEmpty).length,
        greaterThanOrEqualTo(500),
      );
    });

    test('0 fugas y recall >= 0.98 en todos los slices', () {
      final leaks = <String>[];
      final byType = <String, _TypeMetric>{};
      final byKind = <String, _TypeMetric>{};
      var groundTruth = 0;

      for (final c in all) {
        final result = PiiFilter().redact(c.text, patient: c.patient);
        final folded = _fold(result.text);

        for (final span in c.spans) {
          final value = span.value.trim();
          if (value.length < 3) continue;
          groundTruth++;
          final metric = byType.putIfAbsent(span.type, _TypeMetric.new);
          final kindMetric = byKind.putIfAbsent(c.kind, _TypeMetric.new);
          metric.groundTruth++;
          kindMetric.groundTruth++;

          if (folded.contains(_fold(value))) {
            metric.leaks++;
            kindMetric.leaks++;
            if (leaks.length < 20) {
              leaks.add('${c.id} [${c.kind}] ${span.type}: "$value"');
            }
          }
        }
      }

      final totalLeaks = byType.values.fold<int>(0, (a, m) => a + m.leaks);
      final recall = groundTruth == 0
          ? 0.0
          : 1 - (totalLeaks / groundTruth);

      // Se imprime para que CI deje la métrica visible en el log.
      // ignore: avoid_print
      print(
        '[pii-corpus] casos=${all.length} spans=$groundTruth '
        'fugas=$totalLeaks recall=${recall.toStringAsFixed(4)}',
      );
      for (final entry in byType.entries.toList()
        ..sort((a, b) => a.key.compareTo(b.key))) {
        // ignore: avoid_print
        print(
          '[pii-corpus] ${entry.key.padRight(10)} '
          'gt=${entry.value.groundTruth} fugas=${entry.value.leaks}',
        );
      }

      expect(totalLeaks, 0, reason: 'Fugas:\n${leaks.join('\n')}');
      expect(recall, greaterThanOrEqualTo(0.98));
    });

    test('0 falsos positivos en casos negativos (dosis, unidades, cifras)',
        () {
      final falsePositives = <String>[];
      for (final c in negatives) {
        final result = PiiFilter().redact(c.text);
        if (result.mapping.isNotEmpty || result.text != c.text) {
          falsePositives.add(
            '${c.id}: mapping=${result.mapping.keys.join(',')} '
            'texto="${result.text}"',
          );
        }
      }

      expect(falsePositives, isEmpty,
          reason: 'Falsos positivos:\n${falsePositives.take(10).join('\n')}');
    });

    test('los términos clínicos sobreviven a la redacción', () {
      var total = 0;
      var preserved = 0;
      final lost = <String>[];

      for (final c in all) {
        final result = PiiFilter().redact(c.text, patient: c.patient);
        final input = c.text.toLowerCase();
        final output = result.text.toLowerCase();
        for (final term in _clinicalTerms) {
          if (!input.contains(term)) continue;
          total++;
          if (output.contains(term)) {
            preserved++;
          } else if (lost.length < 10) {
            lost.add('${c.id}: "$term"');
          }
        }
      }

      // ignore: avoid_print
      print(
        '[pii-corpus] preservación clínica: '
        '${(preserved / total).toStringAsFixed(4)} ($preserved/$total)',
      );
      expect(lost, isEmpty, reason: 'Términos perdidos:\n${lost.join('\n')}');
      expect(preserved, total);
    });

    test('el gateway no entrega PII al servidor y restaura en RAM', () async {
      // RAG (narrativa), media (OCR/dictado) y tabla.
      final samples = <_CorpusCase>[
        ...all.where((c) => c.kind == 'narrative').take(20),
        ...all.where((c) => c.kind == 'ocr_text').take(10),
        ...all.where((c) => c.kind == 'dictation').take(20),
        ...all.where((c) => c.kind == 'table').take(20),
      ];
      expect(samples, isNotEmpty);

      final gateway = PiiGateway();
      for (final c in samples) {
        String? received;
        final response = await gateway.send<String>(
          text: c.text,
          patient: c.patient,
          remote: (redacted) async {
            received = redacted;
            // Segunda puerta simulada: si llegara un valor del ground truth,
            // el servidor rechazaría la petición.
            for (final span in c.spans) {
              final value = span.value.trim();
              if (value.length >= 3 &&
                  _fold(redacted).contains(_fold(value))) {
                throw StateError('PII residual en ${c.id}: ${span.type}');
              }
            }
            return redacted;
          },
        );

        expect(received, isNotNull);
        expect(response.redaction.mapping, isNotEmpty);
        expect(response.redaction.restore(response.response), c.text);
      }
    });

    test('el mapping no se registra ni se persiste', () {
      final source = File('lib/ai/pii_filter.dart').readAsStringSync();
      for (final forbidden in [
        'dart:io',
        'SharedPreferences',
        'sqflite',
        'Hive',
        'debugPrint',
        'print(',
        'google_mlkit',
      ]) {
        expect(
          source,
          isNot(contains(forbidden)),
          reason: 'pii_filter.dart no debe contener "$forbidden"',
        );
      }

      final sample = all.first;
      final result = PiiFilter().redact(sample.text, patient: sample.patient);
      final serialized =
          jsonEncode(result.entities.map((e) => e.toJson()).toList());
      for (final value in result.mapping.values) {
        expect(serialized, isNot(contains(value)));
      }
    });

    test('la misma implementación sirve a Android, iOS y PWA', () {
      final source = File('lib/ai/pii_filter.dart').readAsStringSync();
      expect(source, isNot(contains('dart:io')));
      expect(source, isNot(contains('Platform.')));
      expect(source, isNot(contains('google_mlkit')));
      // La capa determinista es la misma en las tres plataformas; la segunda
      // puerta del servidor (#229) revalida el texto seudonimizado.
      final result = PiiFilter().redact(
        'Paciente Ana Pérez, cédula V-12345678, correo ana@correo.com.',
        patient: Patient(
          id: 'pwa',
          displayName: 'Ana Pérez',
          documentNumber: 'V-12345678',
          createdAt: DateTime.utc(2026, 1, 1),
          updatedAt: DateTime.utc(2026, 1, 1),
        ),
      );
      expect(result.text, isNot(contains('Ana Pérez')));
      expect(result.text, isNot(contains('V-12345678')));
      expect(result.text, isNot(contains('ana@correo.com')));
    });
  });
}

class _CorpusCase {
  _CorpusCase({
    required this.id,
    required this.kind,
    required this.text,
    required this.spans,
    required this.expectNoRedaction,
  });

  final String id;
  final String kind;
  final String text;
  final List<_Span> spans;
  final bool expectNoRedaction;

  Patient? get patient {
    for (final span in spans) {
      if (span.type == 'PERSON' && span.value.trim().length >= 3) {
        return Patient(
          id: 'corpus-$id',
          displayName: span.value.trim(),
          createdAt: DateTime.utc(2026, 1, 1),
          updatedAt: DateTime.utc(2026, 1, 1),
        );
      }
    }
    return null;
  }
}

class _Span {
  _Span({required this.type, required this.value});

  final String type;
  final String value;
}

class _TypeMetric {
  int groundTruth = 0;
  int leaks = 0;
}

List<_CorpusCase> _loadCorpus(Directory dir) {
  if (!dir.existsSync()) return const [];
  final files = dir
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.json'))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));

  return files.map((file) {
    final data = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    return _CorpusCase(
      id: data['id'] as String,
      kind: data['kind'] as String,
      text: data['text'] as String,
      spans: (data['spans'] as List)
          .cast<Map<String, dynamic>>()
          .map(
            (s) => _Span(
              type: s['type'] as String,
              value: s['value'] as String,
            ),
          )
          .toList(),
      expectNoRedaction: data['expect_no_redaction'] == true,
    );
  }).toList();
}

Directory _repoRoot() {
  var dir = Directory.current;
  for (var i = 0; i < 6; i++) {
    if (Directory('${dir.path}/bench/fixtures/deid').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('No se encontró bench/fixtures/deid desde ${Directory.current}');
}

String _fold(String input) {
  const replacements = {
    'á': 'a',
    'à': 'a',
    'ä': 'a',
    'â': 'a',
    'é': 'e',
    'è': 'e',
    'ë': 'e',
    'ê': 'e',
    'í': 'i',
    'ì': 'i',
    'ï': 'i',
    'î': 'i',
    'ó': 'o',
    'ò': 'o',
    'ö': 'o',
    'ô': 'o',
    'ú': 'u',
    'ù': 'u',
    'ü': 'u',
    'û': 'u',
    'ñ': 'n',
  };
  var result = input.toLowerCase();
  replacements.forEach((from, to) => result = result.replaceAll(from, to));
  return result;
}

const _clinicalTerms = [
  'hemoglobina',
  'creatinina',
  'plaquetas',
  'leucocitos',
  'glicemia',
  'losartán',
  'metformina',
  'omeprazol',
  'acetaminofén',
  'ibuprofeno',
  'diagnóstico',
  'tratamiento',
  'presión arterial',
  'frecuencia cardíaca',
  'mmhg',
  'mg/dl',
  'lpm',
];
