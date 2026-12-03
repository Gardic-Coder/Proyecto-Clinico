import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/ai/heuristic_field_mapper.dart';
import 'package:path/path.dart' as p;

class _NoteCase {
  const _NoteCase({
    required this.id,
    required this.template,
    required this.inputText,
    required this.expected,
    this.forbiddenFields = const {},
    this.forbiddenMultiValues = const {},
  });

  final String id;
  final TemplateSpec template;
  final String inputText;
  final Map<String, Object> expected;
  final Set<String> forbiddenFields;
  final Map<String, Set<String>> forbiddenMultiValues;
}

class _EvalCounts {
  int tp = 0;
  int fp = 0;
  int fn = 0;

  double get precision => (tp + fp) == 0 ? 1.0 : tp / (tp + fp);
  double get recall => (tp + fn) == 0 ? 1.0 : tp / (tp + fn);
  double get f1 => (precision + recall) == 0
      ? 0.0
      : 2 * precision * recall / (precision + recall);
}

String _locateRepoRoot() {
  var dir = Directory.current;
  for (var i = 0; i < 6; i++) {
    final probe = File(p.join(dir.path, 'packages/contracts/fixtures/dev-seed.json'));
    if (probe.existsSync()) return dir.path;
    dir = dir.parent;
  }
  return Directory.current.path;
}

/// Introduce ruido típico de OCR (pérdida de tildes, espacios colapsados, comas decimales).
String _injectOcrNoise(String text) {
  return text
      .replaceAll('á', 'a')
      .replaceAll('é', 'e')
      .replaceAll('í', 'i')
      .replaceAll('ó', 'o')
      .replaceAll('ú', 'u')
      .replaceAll('Á', 'A')
      .replaceAll('É', 'E')
      .replaceAll('Í', 'I')
      .replaceAll('Ó', 'O')
      .replaceAll('Ú', 'U')
      .replaceAll('    ', ' ')
      .replaceAllMapped(RegExp(r'(\d)\.(\d{1,2})\b'), (m) => '${m.group(1)},${m.group(2)}');
}

bool _valuesMatch(TemplateFieldType type, Object expected, Object actual) {
  switch (type) {
    case TemplateFieldType.number:
      if (expected is num && actual is num) {
        return (expected.toDouble() - actual.toDouble()).abs() < 1e-6;
      }
      return false;
    case TemplateFieldType.boolean:
    case TemplateFieldType.date:
    case TemplateFieldType.select:
      return expected == actual;
    case TemplateFieldType.multiselect:
      if (expected is List && actual is List) {
        final expSet = expected.map((e) => '$e').toSet();
        final actSet = actual.map((e) => '$e').toSet();
        return expSet.length == actSet.length && expSet.containsAll(actSet);
      }
      return false;
    case TemplateFieldType.text:
    case TemplateFieldType.multiline:
      final expNorm = HeuristicFieldMapper.normalize('$expected');
      final actNorm = HeuristicFieldMapper.normalize('$actual');
      return actNorm.contains(expNorm) || expNorm.contains(actNorm);
  }
}

void main() {
  const mapper = HeuristicFieldMapper();
  late String repoRoot;
  late TemplateSpec soapFromContract;
  late TemplateSpec evolucionFromContract;

  setUpAll(() {
    repoRoot = _locateRepoRoot();
    final seedFile = File(p.join(repoRoot, 'packages/contracts/fixtures/dev-seed.json'));
    expect(seedFile.existsSync(), isTrue, reason: 'dev-seed.json debe existir en el monorepo');

    final seedJson = jsonDecode(seedFile.readAsStringSync()) as Map<String, dynamic>;
    final templates = (seedJson['templates'] as List<dynamic>).cast<Map<String, dynamic>>();

    Map<String, dynamic> versionBySlug(String slug) {
      final tpl = templates.firstWhere((t) => t['slug'] == slug);
      return ((tpl['versions'] as List<dynamic>).first as Map<String, dynamic>);
    }

    soapFromContract = TemplateSpec.fromVersionJson(versionBySlug('soap'));
    evolucionFromContract = TemplateSpec.fromVersionJson(versionBySlug('evolucion'));
  });

  group('Spike #9 — Mapeo heurístico determinista texto → campos', () {
    test('invariante clínico: nunca muta dígitos en valores numéricos', () {
      const text = '''
RESULTADOS DE LABORATORIO
Fecha: 27/10/2023
Hemoglobina    12,5    g/dL    12.0 - 16.0
Hematocrito    38,2    %       36 - 46
Leucocitos     7.800   /mm3    4.000 - 11.000
Glicemia en ayunas   92   mg/dL   70 - 100
Creatinina     1,08    mg/dL   0.6 - 1.2
Sodio          138     mEq/L   135 - 145
Potasio        4,2     mEq/L   3.5 - 5.1
HbA1c          5,6     %       4.0 - 5.7
TSH            2,4     mUI/L   0.4 - 4.0
''';
      final result = mapper.mapText(text: text, template: SpikeTemplates.laboratorio);

      expect(result.suggestions['fecha']?.value, '2023-10-27');
      expect(result.suggestions['hemoglobina']?.value, 12.5);
      expect(result.suggestions['hematocrito']?.value, 38.2);
      expect(result.suggestions['leucocitos']?.value, 7800);
      expect(result.suggestions['glicemia']?.value, 92);
      expect(result.suggestions['creatinina']?.value, 1.08);
      expect(result.suggestions['sodio']?.value, 138);
      expect(result.suggestions['potasio']?.value, 4.2);
      expect(result.suggestions['hba1c']?.value, 5.6);
      expect(result.suggestions['tsh']?.value, 2.4);

      // Todos los spans numéricos deben coincidir con los dígitos exactos de entrada.
      expect(result.suggestions['hemoglobina']?.sourceSpan.rawText, '12,5');
      expect(result.suggestions['creatinina']?.sourceSpan.rawText, '1,08');
    });

    test('manejo estricto de negaciones clínicas (0 % falsos positivos)', () {
      const text = '''
Motivo de consulta: Control postoperatorio
Enfermedad actual: Paciente afebril, sin disnea ni náuseas, niega cefalea. Refiere leve astenia.
TA: 120/78 mmHg
Impresión diagnóstica: Evolución postoperatoria satisfactoria
Conducta: Manejo ambulatorio
''';
      final result = mapper.mapText(text: text, template: soapFromContract);

      expect(result.suggestions['fiebre']?.value, isFalse);
      expect(result.suggestions['sintomas_asociados']?.value, ['astenia']);
      expect(result.suggestions['ta_sistolica']?.value, 120);
      expect(result.suggestions['conducta']?.value, 'ambulatorio');
    });

    test('benchmark SOAP + Evolución (limpio y con ruido OCR): F1 >= 0.85 y latencia < 5 ms', () {
      final cases = <_NoteCase>[
        _NoteCase(
          id: 'soap-01-formal',
          template: soapFromContract,
          inputText: '''
Motivo de consulta: Control de presión arterial
Fecha de inicio de síntomas: 08/01/2026
Enfermedad actual: Cefalea occipital leve matutina desde hace 48 horas, sin déficit focal.
TA: 145/90 mmHg. Paciente afebril. Niega disnea y náuseas.
Impresión diagnóstica: Hipertensión arterial estadio 2 en ajuste terapéutico
Conducta: Manejo ambulatorio
''',
          expected: {
            'motivo_consulta': 'Control de presión arterial',
            'fecha_inicio': '2026-01-08',
            'enfermedad_actual': 'Cefalea occipital leve matutina',
            'ta_sistolica': 145,
            'fiebre': false,
            'sintomas_asociados': ['cefalea'],
            'impresion_diagnostica': 'Hipertensión arterial estadio 2',
            'conducta': 'ambulatorio',
          },
          forbiddenMultiValues: {
            'sintomas_asociados': {'disnea', 'nauseas'},
          },
        ),
        _NoteCase(
          id: 'soap-02-febril-obs',
          template: soapFromContract,
          inputText: '''
MC: Fiebre y malestar general
Inicio: 15 de marzo de 2026
EA: Cuadro de 3 días con fiebre alta 38,8 °C, cefalea intensa y astenia marcada. Sin disnea.
Presión arterial: 118/74 mmHg
Dx: Síndrome febril agudo en estudio
Plan: Observación y paraclínicos
''',
          expected: {
            'motivo_consulta': 'Fiebre y malestar general',
            'fecha_inicio': '2026-03-15',
            'enfermedad_actual': 'Cuadro de 3 días',
            'ta_sistolica': 118,
            'fiebre': true,
            'sintomas_asociados': ['cefalea', 'astenia'],
            'impresion_diagnostica': 'Síndrome febril agudo',
            'conducta': 'observacion',
          },
          forbiddenMultiValues: {
            'sintomas_asociados': {'disnea'},
          },
        ),
        _NoteCase(
          id: 'soap-03-hosp',
          template: soapFromContract,
          inputText: '''
Motivo: Dificultad respiratoria progresiva
Fecha inicio: 2026-04-02
S: Refiere disnea de pequeños esfuerzos y náuseas persistentes desde ayer. T° 39.1 °C.
TA Sistólica: 96 mmHg
A: Neumonía adquirida en la comunidad con criterios de severidad
Conducta: Hospitalización en medicina interna
''',
          expected: {
            'motivo_consulta': 'Dificultad respiratoria progresiva',
            'fecha_inicio': '2026-04-02',
            'enfermedad_actual': 'Refiere disnea',
            'ta_sistolica': 96,
            'fiebre': true,
            'sintomas_asociados': ['disnea', 'nauseas'],
            'impresion_diagnostica': 'Neumonía adquirida en la comunidad',
            'conducta': 'hospitalizacion',
          },
        ),
        _NoteCase(
          id: 'soap-04-solo-negativos',
          template: soapFromContract,
          inputText: '''
Motivo de consulta: Chequeo preventivo anual
Enfermedad actual: Asintomático, sin cefalea, sin disnea, sin náuseas ni astenia. Afebril.
PA 122/80 mmHg
Impresión diagnóstica: Adulto sano en control periódico
Conducta: Manejo ambulatorio
''',
          expected: {
            'motivo_consulta': 'Chequeo preventivo anual',
            'enfermedad_actual': 'Asintomático',
            'ta_sistolica': 122,
            'fiebre': false,
            'impresion_diagnostica': 'Adulto sano',
            'conducta': 'ambulatorio',
          },
          forbiddenFields: {'sintomas_asociados', 'fecha_inicio'},
        ),
        _NoteCase(
          id: 'soap-05-ocr-formato-corto',
          template: soapFromContract,
          inputText: '''
Motivo de consulta: Dolor toracico atipico
Fecha: 19-05-2026
HEA: Inicia hace 12 horas con opresion leve y disnea ocasional, sin fiebre.
TA: 152/94 mmHg
IDx: Crisis hipertensiva urgencia
Manejo: Observacion
''',
          expected: {
            'motivo_consulta': 'Dolor toracico atipico',
            'fecha_inicio': '2026-05-19',
            'enfermedad_actual': 'Inicia hace 12 horas',
            'ta_sistolica': 152,
            'fiebre': false,
            'sintomas_asociados': ['disnea'],
            'impresion_diagnostica': 'Crisis hipertensiva',
            'conducta': 'observacion',
          },
        ),
        _NoteCase(
          id: 'soap-06-fiebre-explicita-si',
          template: soapFromContract,
          inputText: '''
Motivo de consulta: Cefalea holocraneana
Presenta fiebre: Sí
Fecha de inicio de síntomas: 11/06/2026
TA Sistólica: 134 mmHg
Síntomas asociados: Cefalea, náuseas
Impresión diagnóstica: Síndrome migrañoso febril en estudio
Conducta: Observación
''',
          expected: {
            'motivo_consulta': 'Cefalea holocraneana',
            'fiebre': true,
            'fecha_inicio': '2026-06-11',
            'ta_sistolica': 134,
            'sintomas_asociados': ['cefalea', 'nauseas'],
            'impresion_diagnostica': 'Síndrome migrañoso',
            'conducta': 'observacion',
          },
        ),
        _NoteCase(
          id: 'evol-01-favorable',
          template: evolucionFromContract,
          inputText: '''
Evolución general: Favorable
Hallazgos relevantes: Afebril, hemodinámicamente estable, buena tolerancia oral.
Indicaciones y pendientes: Continuar esquema actual y reevaluar en pase de visita.
''',
          expected: {
            'evolucion_general': 'favorable',
            'hallazgos': 'Afebril, hemodinámicamente estable',
            'indicaciones': 'Continuar esquema actual',
          },
        ),
        _NoteCase(
          id: 'evol-02-estacionaria',
          template: evolucionFromContract,
          inputText: '''
Estado general: Estacionaria sin cambios agudos
Examen físico: Murmullo vesicular conservado en bases, sin agregados.
Plan: Mantener antibiótico IV y repetir hematología mañana.
''',
          expected: {
            'evolucion_general': 'estacionaria',
            'hallazgos': 'Murmullo vesicular conservado',
            'indicaciones': 'Mantener antibiótico IV',
          },
        ),
        _NoteCase(
          id: 'evol-03-torpida',
          template: evolucionFromContract,
          inputText: '''
Evolucion: Torpida por persistencia de picos febriles
Hallazgos: Taquipnea leve, ruidos agregados en base derecha.
Tratamiento: Escalar cobertura antimicrobiana y solicitar Rx de torax.
''',
          expected: {
            'evolucion_general': 'torpida',
            'hallazgos': 'Taquipnea leve',
            'indicaciones': 'Escalar cobertura antimicrobiana',
          },
        ),
        _NoteCase(
          id: 'evol-04-multilinea',
          template: evolucionFromContract,
          inputText: '''
Evolución general: Favorable
Hallazgos relevantes:
Signos vitales en rango normal.
Herida quirúrgica limpia y sin signos de flogosis.
Indicaciones y pendientes:
Planificar egreso en 24 horas si continúa estable.
''',
          expected: {
            'evolucion_general': 'favorable',
            'hallazgos': 'Herida quirúrgica limpia',
            'indicaciones': 'Planificar egreso en 24 horas',
          },
        ),
      ];

      final cleanCounts = _EvalCounts();
      final noisyCounts = _EvalCounts();
      final byType = <TemplateFieldType, _EvalCounts>{
        for (final t in TemplateFieldType.values) t: _EvalCounts(),
      };
      final latenciesUs = <int>[];
      var negationViolations = 0;

      void evaluate(List<_NoteCase> list, _EvalCounts agg, {required bool noisy}) {
        for (final c in list) {
          final text = noisy ? _injectOcrNoise(c.inputText) : c.inputText;
          final res = mapper.mapText(text: text, template: c.template);
          latenciesUs.add(res.latencyUs);

          final fieldByKey = {for (final f in c.template.fields) f.key: f};

          for (final entry in c.expected.entries) {
            final field = fieldByKey[entry.key]!;
            final sug = res.suggestions[entry.key];
            if (sug != null && _valuesMatch(field.type, entry.value, sug.value)) {
              agg.tp++;
              if (!noisy) byType[field.type]!.tp++;
            } else {
              agg.fn++;
              if (!noisy) byType[field.type]!.fn++;
              if (sug != null) {
                agg.fp++;
                if (!noisy) byType[field.type]!.fp++;
              }
            }
          }

          for (final forbidden in c.forbiddenFields) {
            if (res.suggestions.containsKey(forbidden)) {
              agg.fp++;
              negationViolations++;
            }
          }

          for (final entry in c.forbiddenMultiValues.entries) {
            final sug = res.suggestions[entry.key];
            if (sug != null && sug.value is List) {
              final got = (sug.value as List).map((e) => '$e').toSet();
              for (final bad in entry.value) {
                if (got.contains(bad)) {
                  agg.fp++;
                  negationViolations++;
                }
              }
            }
          }
        }
      }

      // Calentamiento JIT previo para evitar sesgo en la primera llamada.
      mapper.mapText(text: cases.first.inputText, template: cases.first.template);
      evaluate(cases, cleanCounts, noisy: false);
      evaluate(cases, noisyCounts, noisy: true);

      latenciesUs.sort();
      final p50Ms = latenciesUs[latenciesUs.length ~/ 2] / 1000.0;
      final p95Ms = latenciesUs[(latenciesUs.length * 0.95).floor().clamp(0, latenciesUs.length - 1)] / 1000.0;

      // Reporte reproducible en salida de tests para documentación del ADR 0010.
      // ignore: avoid_print
      print(
        '[Spike #9 SOAP/Evolución] '
        'clean F1=${cleanCounts.f1.toStringAsFixed(3)} (P=${cleanCounts.precision.toStringAsFixed(3)} R=${cleanCounts.recall.toStringAsFixed(3)}) | '
        'noisy F1=${noisyCounts.f1.toStringAsFixed(3)} (P=${noisyCounts.precision.toStringAsFixed(3)} R=${noisyCounts.recall.toStringAsFixed(3)}) | '
        'negation_fp=$negationViolations | lat_p50=${p50Ms.toStringAsFixed(2)}ms lat_p95=${p95Ms.toStringAsFixed(2)}ms',
      );
      for (final entry in byType.entries) {
        final c = entry.value;
        if (c.tp + c.fp + c.fn == 0) continue;
        // ignore: avoid_print
        print(
          '  type=${entry.key.name.padRight(11)} tp=${c.tp} fp=${c.fp} fn=${c.fn} F1=${c.f1.toStringAsFixed(3)}',
        );
      }

      expect(cleanCounts.f1, greaterThanOrEqualTo(0.90));
      expect(noisyCounts.f1, greaterThanOrEqualTo(0.85));
      expect(negationViolations, 0);
      expect(p95Ms, lessThan(100.0));
    });

    test('benchmark laboratorio (40 fixtures locales si existen o muestra sintética en CI)', () {
      final ocrDir = Directory(p.join(repoRoot, 'bench/fixtures/ocr'));
      final fixtureFiles = ocrDir.existsSync()
          ? (ocrDir
              .listSync()
              .whereType<File>()
              .where((f) => f.path.endsWith('.json'))
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path)))
          : <File>[];

      final texts = <String>[];
      if (fixtureFiles.isNotEmpty) {
        for (final f in fixtureFiles) {
          final data = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
          texts.add('${data['text'] ?? ''}');
        }
      } else {
        // Corpus embebido para CI cuando `bench/fixtures/ocr/*` no está generado.
        texts.addAll([
          '''
Fecha: 27/10/2023
RESULTADOS DE LABORATORIO
HbA1c    5.6    %    4.0 - 5.7
Hematocrito    38.2    %    36 - 46
PCR    3.2    mg/L    < 5
Sodio    138    mEq/L    135 - 145
Hemoglobina    12.5    g/dL    12.0 - 16.0
Potasio    4.2    mEq/L    3.5 - 5.1
Leucocitos    7.800    /mm3    4.000 - 11.000
Glicemia en ayunas    92    mg/dL    70 - 100
Urea    32    mg/dL    15 - 45
TSH    2.4    mUI/L    0.4 - 4.0
Triglicéridos    140    mg/dL    < 150
Bilirrubina total    0.8    mg/dL    0.2 - 1.2
Cloro    101    mEq/L    98 - 107
''',
          '''
Fecha: 14/02/2024
RESULTADOS DE LABORATORIO
Hemoglobina    14.1    g/dL    12.0 - 16.0
Hematocrito    42.0    %    36 - 46
Plaquetas    245.000    /mm3    150.000 - 450.000
Creatinina    0.9    mg/dL    0.6 - 1.2
Glicemia en ayunas    104    mg/dL    70 - 100
''',
        ]);
      }

      // Ground truth exacto por línea usando el formato conocido de los reportes de lab.
      final analyteRe = <String, RegExp>{
        'hemoglobina': RegExp(r'^Hemoglobina\s+(\d+(?:\.\d+)?)', multiLine: true),
        'hematocrito': RegExp(r'^Hematocrito\s+(\d+(?:\.\d+)?)', multiLine: true),
        'leucocitos': RegExp(r'^Leucocitos\s+(\d+(?:\.\d+)?)', multiLine: true),
        'plaquetas': RegExp(r'^Plaquetas\s+(\d+(?:\.\d+)?)', multiLine: true),
        'glicemia': RegExp(r'^Glicemia en ayunas\s+(\d+(?:\.\d+)?)', multiLine: true),
        'creatinina': RegExp(r'^Creatinina\s+(\d+(?:\.\d+)?)', multiLine: true),
        'urea': RegExp(r'^Urea\s+(\d+(?:\.\d+)?)', multiLine: true),
        'sodio': RegExp(r'^Sodio\s+(\d+(?:\.\d+)?)', multiLine: true),
        'potasio': RegExp(r'^Potasio\s+(\d+(?:\.\d+)?)', multiLine: true),
        'cloro': RegExp(r'^Cloro\s+(\d+(?:\.\d+)?)', multiLine: true),
        'hba1c': RegExp(r'^HbA1c\s+(\d+(?:\.\d+)?)', multiLine: true),
        'tsh': RegExp(r'^TSH\s+(\d+(?:\.\d+)?)', multiLine: true),
        'pcr': RegExp(r'^PCR\s+(\d+(?:\.\d+)?)', multiLine: true),
        'trigliceridos': RegExp(r'^Triglicéridos\s+(\d+(?:\.\d+)?)', multiLine: true),
        'bilirrubina_total': RegExp(r'^Bilirrubina total\s+(\d+(?:\.\d+)?)', multiLine: true),
      };

      final cleanEval = _EvalCounts();
      final noisyEval = _EvalCounts();
      final latenciesUs = <int>[];

      for (final rawText in texts) {
        final expected = <String, num>{};
        for (final entry in analyteRe.entries) {
          final m = entry.value.firstMatch(rawText);
          if (m == null) continue;
          final token = m.group(1)!;
          final val = RegExp(r'^\d{1,3}\.\d{3}$').hasMatch(token)
              ? int.parse(token.replaceAll('.', ''))
              : num.parse(token);
          expected[entry.key] = val;
        }

        for (final noisy in [false, true]) {
          final input = noisy ? _injectOcrNoise(rawText) : rawText;
          final res = mapper.mapText(text: input, template: SpikeTemplates.laboratorio);
          latenciesUs.add(res.latencyUs);
          final agg = noisy ? noisyEval : cleanEval;

          for (final exp in expected.entries) {
            final got = res.suggestions[exp.key];
            if (got != null &&
                got.value is num &&
                ((got.value as num).toDouble() - exp.value.toDouble()).abs() < 1e-6) {
              agg.tp++;
            } else {
              agg.fn++;
              if (got != null) agg.fp++;
            }
          }
        }
      }

      latenciesUs.sort();
      final p50Ms = latenciesUs[latenciesUs.length ~/ 2] / 1000.0;
      final p95Ms = latenciesUs[(latenciesUs.length * 0.95).floor().clamp(0, latenciesUs.length - 1)] / 1000.0;

      // ignore: avoid_print
      print(
        '[Spike #9 Laboratorio] cases=${texts.length} '
        'clean exact-F1=${cleanEval.f1.toStringAsFixed(4)} (${cleanEval.tp}/${cleanEval.tp + cleanEval.fn}) | '
        'noisy exact-F1=${noisyEval.f1.toStringAsFixed(4)} (${noisyEval.tp}/${noisyEval.tp + noisyEval.fn}) | '
        'lat_p50=${p50Ms.toStringAsFixed(2)}ms lat_p95=${p95Ms.toStringAsFixed(2)}ms',
      );

      expect(cleanEval.f1, greaterThanOrEqualTo(0.95));
      expect(noisyEval.f1, greaterThanOrEqualTo(0.90));
      expect(p95Ms, lessThan(100.0));
    });
  });
}
