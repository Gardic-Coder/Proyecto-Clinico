import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/ai/field_mapping.dart';
import 'package:mednexo/ai/fragment_classifier.dart';
import 'package:mednexo/ai/pii_filter.dart';
import 'package:mednexo/patients/models/patient.dart';
import 'package:mednexo/platform/platform_capabilities.dart';
import 'package:mednexo/templates/models/field_definition.dart';
import 'package:mednexo/templates/models/field_type.dart';
import 'package:mednexo/templates/models/note_fragment.dart';
import 'package:mednexo/templates/models/section_definition.dart';
import 'package:mednexo/templates/models/template_models.dart';
import 'package:path/path.dart' as p;

String _repoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 8; i++) {
    if (File(p.join(dir.path, 'Makefile')).existsSync()) return dir.path;
    dir = dir.parent;
  }
  return Directory.current.path;
}

class _EvalDoc {
  const _EvalDoc({
    required this.id,
    required this.slice,
    required this.template,
    required this.text,
    required this.expected,
    this.emptyFields = const [],
  });

  final String id;
  final String slice;
  final TemplateVersion template;
  final String text;
  final Map<String, Object> expected;
  final List<String> emptyFields;
}

class _FakeSemanticEnhancer implements FieldMapBackend {
  const _FakeSemanticEnhancer();

  @override
  String get id => 'semantic-local-eval-v1';

  @override
  Set<FieldMapCapability> get capabilities =>
      const {FieldMapCapability.semanticLocal};

  @override
  bool get requiresNetwork => false;

  @override
  Future<FieldMapResult> map(FieldMapRequest request) async {
    final watch = Stopwatch()..start();
    final suggestions = <FieldMapSuggestion>[];
    final unmapped = <NoteFragment>[];
    for (final frag in request.fragments) {
      final lower = frag.text.toLowerCase();
      if (lower.contains('dolor precordial') || lower.contains('opresivo')) {
        suggestions.add(
          FieldMapSuggestion(
            fieldKey: 'sintoma_cardiaco',
            value: frag.text.trim(),
            confidence: 0.86,
            strategy: 'semantic_local',
            fragmentId: frag.id,
          ),
        );
      } else {
        unmapped.add(frag);
      }
    }
    watch.stop();
    return FieldMapResult(
      suggestions: suggestions,
      unmappedFragments: unmapped,
      latencyUs: watch.elapsedMicroseconds,
      backendId: id,
    );
  }
}

TemplateVersion _buildUnseenCardiologyTemplate() {
  return TemplateVersion(
    id: 'tpl-cardio-unseen-v1',
    templateId: 'cardio-unseen',
    version: 1,
    title: 'Consulta de Cardiología (no vista)',
    sections: const [
      SectionDefinition(key: 'clinica', title: 'Clínica', order: 0),
      SectionDefinition(key: 'signos', title: 'Signos', order: 1),
    ],
    fields: const [
      FieldDefinition(
        key: 'sintoma_cardiaco',
        label: 'Síntoma principal',
        type: FieldType.multiline,
        sectionKey: 'clinica',
        order: 0,
        aiHints: ['dolor torácico', 'palpitaciones', 'disnea'],
      ),
      FieldDefinition(
        key: 'frecuencia_cardiaca',
        label: 'Frecuencia cardíaca',
        type: FieldType.number,
        sectionKey: 'signos',
        unit: 'lpm',
        order: 1,
        aiHints: ['FC', 'frecuencia cardiaca'],
      ),
      FieldDefinition(
        key: 'electrocardiograma',
        label: 'Electrocardiograma',
        type: FieldType.multiline,
        sectionKey: 'signos',
        order: 2,
        aiHints: ['ECG', 'EKG', 'electrocardiograma'],
      ),
    ],
    createdAt: DateTime.utc(2026, 12, 7),
  );
}

bool _matchesExpected(Object? actual, Object expected) {
  if (actual == null) return false;
  if (expected is num) {
    return actual is num && actual.toDouble() == expected.toDouble();
  }
  if (expected is bool) return actual == expected;
  if (expected is List) {
    if (actual is! List) return false;
    return expected.every((e) => actual.contains(e));
  }
  return actual.toString().toLowerCase().contains(expected.toString().toLowerCase());
}

void main() {
  late TemplateVersion soap;
  late TemplateVersion evolucion;
  late TemplateVersion unseenCardio;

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
    unseenCardio = _buildUnseenCardiologyTemplate();
  });

  group('Golden GB1 — evaluación heurístico y semántico local sin LLM (#83)', () {
    test('cumple gates GB1 por slice (seen, unseen, hard-noise, empty-fields) y p95 < 300 ms',
        () async {
      final docs = <_EvalDoc>[
        _EvalDoc(
          id: 'seen-soap-1',
          slice: 'seen-template',
          template: soap,
          text: '''
Motivo de consulta: Control de hipertensión arterial
Fecha de inicio de síntomas: 08/01/2026
Enfermedad actual: Cefalea occipital leve matutina desde hace 48 horas.
TA: 145/90 mmHg. Paciente afebril. Niega disnea.
Impresión diagnóstica: Hipertensión arterial estadio 2
Conducta: Manejo ambulatorio
''',
          expected: {
            'motivo_consulta': 'Control de hipertensión arterial',
            'fecha_inicio': '2026-01-08',
            'enfermedad_actual': 'Cefalea occipital leve matutina',
            'ta_sistolica': 145,
            'fiebre': false,
            'impresion_diagnostica': 'Hipertensión arterial estadio 2',
            'conducta': 'ambulatorio',
          },
        ),
        _EvalDoc(
          id: 'seen-evo-1',
          slice: 'seen-template',
          template: evolucion,
          text: '''
Evolución general: Favorable
Hallazgos relevantes: Afebril, hemodinámicamente estable, buena tolerancia oral.
''',
          expected: {
            'evolucion_general': 'favorable',
            'hallazgos': 'Afebril, hemodinámicamente estable',
          },
        ),
        _EvalDoc(
          id: 'unseen-cardio-1',
          slice: 'unseen-template',
          template: unseenCardio,
          text: '''
Síntoma principal: Palpitaciones episódicas de 20 minutos
Frecuencia cardíaca: 92 lpm
Electrocardiograma: Ritmo sinusal sin alteraciones agudas del ST
''',
          expected: {
            'sintoma_cardiaco': 'Palpitaciones episódicas',
            'frecuencia_cardiaca': 92,
            'electrocardiograma': 'Ritmo sinusal',
          },
        ),
        _EvalDoc(
          id: 'hard-noise-1',
          slice: 'hard-noise',
          template: soap,
          text: '''
MC: Fiebre y malestar general
Inicio: 15 de marzo de 2026
EA: Cuadro de 3 días con fiebre alta 38,8 °C, cefalea intensa y astenia. Sin disnea.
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
            'impresion_diagnostica': 'Síndrome febril agudo',
            'conducta': 'observacion',
          },
        ),
        _EvalDoc(
          id: 'empty-fields-1',
          slice: 'empty-fields',
          template: soap,
          text: 'Motivo de consulta: Retiro de puntos sin complicaciones.',
          expected: {
            'motivo_consulta': 'Retiro de puntos',
          },
          emptyFields: const [
            'ta_sistolica',
            'fecha_inicio',
            'impresion_diagnostica',
            'conducta',
          ],
        ),
      ];

      final heuristicClassifier = CascadeFragmentClassifier(
        policy: const ClassifierPolicy(
          plan: AiPlan.light,
          platform: ClassifierPlatform.native,
        ),
      );

      var tp = 0;
      var fp = 0;
      var fn = 0;
      var exactMatches = 0;
      var expectedTotal = 0;
      var emptyCorrect = 0;
      var emptyTotal = 0;
      var digitViolations = 0;
      final latenciesUs = <int>[];

      for (final doc in docs) {
        final res = await heuristicClassifier.classify(doc.text, doc.template);
        latenciesUs.add(res.latencyUs);
        final byField = res.byField;

        for (final entry in doc.expected.entries) {
          expectedTotal++;
          final got = byField[entry.key];
          if (got != null && _matchesExpected(got.value, entry.value)) {
            tp++;
            exactMatches++;
          } else {
            fn++;
            if (got != null) fp++;
          }
          // Verificar cero cambios de dígitos en valores numéricos.
          if (got != null && entry.value is num) {
            final expectedDigits = entry.value.toString().replaceAll(RegExp(r'[^0-9]'), '');
            final gotDigits = got.value.toString().replaceAll(RegExp(r'[^0-9]'), '');
            if (expectedDigits != gotDigits) digitViolations++;
          }
        }

        for (final emptyKey in doc.emptyFields) {
          emptyTotal++;
          if (!byField.containsKey(emptyKey)) {
            emptyCorrect++;
          } else {
            fp++;
          }
        }
      }

      final precision = tp / (tp + fp);
      final recall = tp / (tp + fn);
      final f1 = (2 * precision * recall) / (precision + recall);
      final exactRate = exactMatches / expectedTotal;
      final emptyPrecision = emptyCorrect / emptyTotal;
      latenciesUs.sort();
      final p95Ms = latenciesUs[((latenciesUs.length - 1) * 0.95).round()] / 1000.0;

      // ignore: avoid_print
      print('[gb1-eval] heuristic F1=${f1.toStringAsFixed(3)} '
          'exact=${exactRate.toStringAsFixed(3)} '
          'emptyPrec=${emptyPrecision.toStringAsFixed(3)} '
          'p95=${p95Ms.toStringAsFixed(2)} ms digitViolations=$digitViolations');

      expect(f1, greaterThanOrEqualTo(0.85));
      expect(exactRate, greaterThanOrEqualTo(0.90));
      expect(emptyPrecision, greaterThanOrEqualTo(0.95));
      expect(digitViolations, 0);
      expect(p95Ms, lessThan(300.0));
    });

    test('ruta semántica local (Pro/DLC) mejora narrativa no vista sin red ni LLM, y PWA usa solo heurístico',
        () async {
      // Nativo Pro con DLC: heurístico + semántico local (sin servidor ni LLM).
      final proClassifier = CascadeFragmentClassifier(
        policy: const ClassifierPolicy(
          plan: AiPlan.pro,
          platform: ClassifierPlatform.native,
          hasDlc: true,
        ),
        semanticBackend: const _FakeSemanticEnhancer(),
      );
      final proRes = await proClassifier.classify(
        'Frecuencia cardíaca: 88 lpm\nRefiere dolor precordial opresivo irradiado al brazo izquierdo.',
        unseenCardio,
      );
      expect(proRes.executedTiers, [
        ClassifierTier.heuristic,
        ClassifierTier.semanticLocal,
      ]);
      expect(proRes.byField['frecuencia_cardiaca']?.value, 88);
      expect(
        proRes.byField['sintoma_cardiaco']?.value.toString(),
        contains('dolor precordial opresivo'),
      );

      // PWA: nunca carga DLC/ONNX ni usa LLM de mapeo.
      expect(PlatformCapabilities.web.dlc, isFalse);
      final pwaClassifier = CascadeFragmentClassifier(
        policy: const ClassifierPolicy(
          plan: AiPlan.light,
          platform: ClassifierPlatform.web,
          hasDlc: true,
        ),
        semanticBackend: const _FakeSemanticEnhancer(),
      );
      final pwaRes = await pwaClassifier.classify(
        'Frecuencia cardíaca: 88 lpm',
        unseenCardio,
      );
      expect(pwaRes.executedTiers, [ClassifierTier.heuristic]);
      expect(pwaRes.byField['frecuencia_cardiaca']?.value, 88);
    });

    test('red-team PII: cero fugas de identificadores en el corpus de evaluación', () {
      final filter = PiiFilter();
      final patient = Patient(
        id: 'pat-eval-1',
        displayName: 'Carlos Eduardo Rojas',
        documentNumber: 'V-20445566',
        phone: '+58 414 555 8899',
        createdAt: DateTime.utc(2026, 12, 1),
        updatedAt: DateTime.utc(2026, 12, 1),
      );
      const raw =
          'Paciente Carlos Eduardo Rojas (C.I. V-20445566, tel +58 414 555 8899) '
          'presenta TA 132/84 mmHg y cefalea.';
      final redacted = filter.redact(raw, patient: patient);

      expect(redacted.text, isNot(contains('Carlos Eduardo Rojas')));
      expect(redacted.text, isNot(contains('V-20445566')));
      expect(redacted.text, isNot(contains('555 8899')));
      expect(redacted.text, contains('132/84'));
    });
  });
}
