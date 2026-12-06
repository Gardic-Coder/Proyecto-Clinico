import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/ai/field_mapping.dart';
import 'package:mednexo/ai/heuristic_field_mapper.dart';
import 'package:mednexo/templates/models/field_definition.dart';
import 'package:mednexo/templates/models/field_type.dart';
import 'package:mednexo/templates/models/note_fragment.dart';
import 'package:mednexo/templates/models/section_definition.dart';
import 'package:mednexo/templates/models/template_models.dart';
import 'package:path/path.dart' as p;

void main() {
  const backend = HeuristicFieldMapBackend();
  late TemplateVersion soap;
  late TemplateVersion evolucion;

  setUpAll(() {
    final seed = jsonDecode(
      File(p.join(_repoRoot(), 'packages/contracts/fixtures/dev-seed.json'))
          .readAsStringSync(),
    ) as Map<String, dynamic>;
    final templates =
        (seed['templates'] as List<dynamic>).cast<Map<String, dynamic>>();
    TemplateVersion versionBySlug(String slug) {
      final tpl = templates.firstWhere((t) => t['slug'] == slug);
      return TemplateVersion.fromJson(
        Map<String, dynamic>.from(
          (tpl['versions'] as List<dynamic>).first as Map,
        ),
      );
    }

    soap = versionBySlug('soap');
    evolucion = versionBySlug('evolucion');
  });

  group('Mapeo heurístico por fragmentos (#29)', () {
    test('mapea SOAP y conserva el fragmento de origen', () async {
      final fragments = [
        _fragment('Motivo de consulta: Control de presión arterial', 0),
        _fragment(
          'Enfermedad actual: Cefalea occipital leve matutina desde hace 48 horas.',
          1,
        ),
        _fragment(
          'TA: 145/90 mmHg. Paciente afebril. Niega disnea y náuseas.',
          2,
          source: NoteFragmentSource.asr,
        ),
        _fragment('Conducta: Manejo ambulatorio', 3),
      ];

      final result = await backend.map(
        FieldMapRequest(fragments: fragments, template: soap),
      );

      expect(result.suggestions, isNotEmpty);
      expect(result.byField['motivo_consulta']?.value,
          'Control de presión arterial');
      expect(result.byField['motivo_consulta']?.fragmentId, fragments[0].id);
      expect(result.byField['ta_sistolica']?.value, 145);
      expect(result.byField['ta_sistolica']?.fragmentId, fragments[2].id);
      expect(result.byField['ta_sistolica']?.fragmentId, fragments[2].id);
      expect(result.byField['fiebre']?.value, isFalse);
      expect(result.byField['conducta']?.value, 'ambulatorio');
      expect(result.byField['conducta']?.fragmentId, fragments[3].id);
      expect(result.unmappedFragments, isNot(contains(fragments[0])));
    });

    test('F1 por campo >= 0.85 en el golden set SOAP/Evolución', () async {
      final cases = <_Case>[
        _Case(
          template: soap,
          text: '''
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
        ),
        _Case(
          template: soap,
          text: '''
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
        ),
        _Case(
          template: evolucion,
          text: '''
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
      ];

      var tp = 0;
      var fp = 0;
      var fn = 0;
      for (final c in cases) {
        final result = await backend.map(
          FieldMapRequest(
            fragments: _fragmentsFromLines(c.text),
            template: c.template,
          ),
        );
        final fields = {for (final f in c.template.fields) f.key: f};
        for (final entry in c.expected.entries) {
          final field = fields[entry.key]!;
          final got = result.byField[entry.key];
          if (got != null && _matches(field.type, entry.value, got.value)) {
            tp++;
          } else {
            fn++;
            if (got != null) fp++;
          }
        }
      }
      final precision = tp + fp == 0 ? 1.0 : tp / (tp + fp);
      final recall = tp + fn == 0 ? 1.0 : tp / (tp + fn);
      final f1 = precision + recall == 0
          ? 0.0
          : 2 * precision * recall / (precision + recall);
      // ignore: avoid_print
      print(
        '[field-map] golden F1=${f1.toStringAsFixed(3)} '
        '(P=${precision.toStringAsFixed(3)} R=${recall.toStringAsFixed(3)}, '
        'tp=$tp fp=$fp fn=$fn)',
      );
      expect(f1, greaterThanOrEqualTo(0.85));
    });

    test('cero cambios de dígitos en valores numéricos', () async {
      final template = _labTemplate();
      const text = '''
Fecha: 27/10/2023
Hemoglobina    12,5    g/dL    12.0 - 16.0
Leucocitos     7.800   /mm3    4.000 - 11.000
Creatinina     1,08    mg/dL   0.6 - 1.2
''';
      final result = await backend.map(
        FieldMapRequest(fragments: _fragmentsFromLines(text), template: template),
      );

      expect(result.byField['fecha']?.value, '2023-10-27');
      expect(result.byField['hemoglobina']?.value, 12.5);
      expect(result.byField['hemoglobina']?.sourceSpan?.rawText, '12,5');
      expect(result.byField['leucocitos']?.value, 7800);
      expect(result.byField['leucocitos']?.sourceSpan?.rawText, '7.800');
      expect(result.byField['creatinina']?.value, 1.08);
      expect(result.byField['creatinina']?.sourceSpan?.rawText, '1,08');
    });

    test('negaciones y campos vacíos no generan falsos positivos', () async {
      final result = await backend.map(
        FieldMapRequest(
          fragments: _fragmentsFromLines('''
Motivo de consulta: Chequeo preventivo anual
Enfermedad actual: Asintomático, sin cefalea, sin disnea, sin náuseas ni astenia. Afebril.
TA: 122/80 mmHg
Impresión diagnóstica: Adulto sano en control periódico
Conducta: Manejo ambulatorio
'''),
          template: soap,
        ),
      );

      expect(result.byField['fiebre']?.value, isFalse);
      expect(result.byField['sintomas_asociados'], isNull);
      expect(result.byField['fecha_inicio'], isNull);
    });

    test('detecta identidad (nombre y cédula) y marca revisión si es débil',
        () async {
      final template = _identityTemplate();
      final fragments = _fragmentsFromLines(
        'Paciente: Ana Pérez, C.I. V-12345678, teléfono 0414-555-0101, '
        'correo ana.perez@correo.com, dirección Av. Libertador, edificio Sol.',
      );
      final result = await backend.map(
        FieldMapRequest(fragments: fragments, template: template),
      );

      expect(result.byField['nombre_paciente']?.value, contains('Ana Pérez'));
      expect(result.byField['cedula_paciente']?.value, 'V-12345678');
      expect(result.byField['telefono_paciente']?.value, '0414-555-0101');
      expect(result.byField['correo_paciente']?.value,
          'ana.perez@correo.com');
      expect(result.byField['direccion_paciente']?.value,
          contains('Av. Libertador'));
      expect(result.byField['nombre_paciente']?.fragmentId, fragments.first.id);
    });

    test('latencia p95 < 10 ms por nota', () async {
      final fragments = _fragmentsFromLines('''
Motivo de consulta: Control de presión arterial
Fecha de inicio de síntomas: 08/01/2026
Enfermedad actual: Cefalea occipital leve matutina desde hace 48 horas, sin déficit focal.
TA: 145/90 mmHg. Paciente afebril. Niega disnea y náuseas.
Impresión diagnóstica: Hipertensión arterial estadio 2 en ajuste terapéutico
Conducta: Manejo ambulatorio
''');
      // Calentamiento JIT.
      await backend.map(FieldMapRequest(fragments: fragments, template: soap));

      final latencies = <double>[];
      for (var i = 0; i < 60; i++) {
        final result = await backend.map(
          FieldMapRequest(fragments: fragments, template: soap),
        );
        latencies.add(result.latencyMs);
      }
      latencies.sort();
      final p95 = latencies[(latencies.length * 0.95).floor().clamp(0, latencies.length - 1)];
      // ignore: avoid_print
      print('[field-map] latencia p95=${p95.toStringAsFixed(2)} ms');
      expect(p95, lessThan(10.0));
    });

    test('el servicio selecciona el backend heurístico sin red', () async {
      final service = FieldMapService(backends: const [backend]);
      final selected = service.select();
      expect(selected?.id, 'heuristic-v1');
      expect(selected?.requiresNetwork, isFalse);

      final result = await service.map(
        FieldMapRequest(
          fragments: [_fragment('TA: 120/80 mmHg', 0)],
          template: soap,
        ),
      );
      expect(result.byField['ta_sistolica']?.value, 120);
    });

    test('el mapeo es Dart puro y compatible con PWA', () {
      final source = File('lib/ai/field_mapping.dart').readAsStringSync();
      expect(source, isNot(contains('dart:io')));
      expect(source, isNot(contains('google_mlkit')));
      expect(source, isNot(contains('Platform.')));
    });
  });
}

class _Case {
  const _Case({
    required this.template,
    required this.text,
    required this.expected,
  });

  final TemplateVersion template;
  final String text;
  final Map<String, Object> expected;
}

NoteFragment _fragment(
  String text,
  int order, {
  NoteFragmentSource source = NoteFragmentSource.manual,
}) {
  return NoteFragment(
    id: 'frag-$order',
    noteId: 'note-1',
    text: text.trim(),
    source: source,
    orderIndex: order,
    createdAt: DateTime.utc(2026, 1, 1),
    updatedAt: DateTime.utc(2026, 1, 1),
  );
}

List<NoteFragment> _fragmentsFromLines(String text) {
  final lines = text
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
  return [
    for (var i = 0; i < lines.length; i++) _fragment(lines[i], i),
  ];
}

TemplateVersion _labTemplate() {
  const section = SectionDefinition(key: 'lab', title: 'Laboratorio', order: 0);
  return TemplateVersion(
    id: 'lab',
    templateId: 'lab',
    version: 1,
    title: 'Laboratorio',
    sections: const [section],
    fields: const [
      FieldDefinition(
        key: 'fecha',
        label: 'Fecha',
        order: 0,
        type: FieldType.date,
        sectionKey: 'lab',
      ),
      FieldDefinition(
        key: 'hemoglobina',
        label: 'Hemoglobina',
        order: 1,
        type: FieldType.number,
        unit: 'g/dL',
        sectionKey: 'lab',
      ),
      FieldDefinition(
        key: 'leucocitos',
        label: 'Leucocitos',
        order: 2,
        type: FieldType.number,
        unit: '/mm3',
        sectionKey: 'lab',
      ),
      FieldDefinition(
        key: 'creatinina',
        label: 'Creatinina',
        order: 3,
        type: FieldType.number,
        unit: 'mg/dL',
        sectionKey: 'lab',
      ),
    ],
    createdAt: DateTime.utc(2026, 1, 1),
  );
}

TemplateVersion _identityTemplate() {
  const section = SectionDefinition(key: 'id', title: 'Identificación', order: 0);
  const fields = [
    FieldDefinition(
      key: 'nombre_paciente',
      label: 'Nombre del paciente',
      order: 0,
      type: FieldType.text,
      sectionKey: 'id',
    ),
    FieldDefinition(
      key: 'cedula_paciente',
      label: 'Documento de identidad',
      order: 1,
      type: FieldType.text,
      subtype: FieldSubtype.identifier,
      sectionKey: 'id',
    ),
    FieldDefinition(
      key: 'telefono_paciente',
      label: 'Teléfono de contacto',
      order: 2,
      type: FieldType.text,
      sectionKey: 'id',
    ),
    FieldDefinition(
      key: 'correo_paciente',
      label: 'Correo electrónico',
      order: 3,
      type: FieldType.text,
      sectionKey: 'id',
    ),
    FieldDefinition(
      key: 'direccion_paciente',
      label: 'Dirección',
      order: 4,
      type: FieldType.text,
      sectionKey: 'id',
    ),
  ];
  return TemplateVersion(
    id: 'identity',
    templateId: 'identity',
    version: 1,
    title: 'Identificación',
    sections: const [section],
    fields: fields,
    createdAt: DateTime.utc(2026, 1, 1),
  );
}

bool _matches(FieldType type, Object expected, Object actual) {
  switch (type) {
    case FieldType.number:
      return expected is num &&
          actual is num &&
          (expected.toDouble() - actual.toDouble()).abs() < 1e-6;
    case FieldType.boolean:
    case FieldType.date:
    case FieldType.datetime:
    case FieldType.select:
      return expected == actual;
    case FieldType.multiselect:
      if (expected is List && actual is List) {
        final a = expected.map((e) => '$e').toSet();
        final b = actual.map((e) => '$e').toSet();
        return a.length == b.length && a.containsAll(b);
      }
      return false;
    case FieldType.text:
    case FieldType.multiline:
      final e = HeuristicFieldMapper.normalize('$expected');
      final a = HeuristicFieldMapper.normalize('$actual');
      return a.contains(e) || e.contains(a);
  }
}

String _repoRoot() {
  var dir = Directory.current;
  for (var i = 0; i < 6; i++) {
    if (File(p.join(dir.path, 'packages/contracts/fixtures/dev-seed.json'))
        .existsSync()) {
      return dir.path;
    }
    dir = dir.parent;
  }
  throw StateError('No se encontró la raíz del repositorio');
}
