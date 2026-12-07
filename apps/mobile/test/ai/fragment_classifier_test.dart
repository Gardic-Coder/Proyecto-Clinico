import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/ai/field_mapping.dart';
import 'package:mednexo/ai/fragment_classifier.dart';
import 'package:mednexo/ai/pii_filter.dart';
import 'package:mednexo/patients/models/patient.dart';
import 'package:mednexo/templates/models/note_fragment.dart';
import 'package:mednexo/templates/models/template_models.dart';
import 'package:path/path.dart' as p;

class _FakeBackend implements FieldMapBackend {
  _FakeBackend({
    required this.id,
    required this.capabilities,
    this.requiresNetwork = false,
    this.shouldThrow = false,
  });

  @override
  final String id;
  @override
  final Set<FieldMapCapability> capabilities;
  @override
  final bool requiresNetwork;

  final bool shouldThrow;
  int calls = 0;

  @override
  Future<FieldMapResult> map(FieldMapRequest request) async {
    calls++;
    if (shouldThrow) {
      throw StateError('backend $id failed');
    }
    return FieldMapResult(
      suggestions: const [],
      unmappedFragments: const [],
      latencyUs: 100,
      backendId: id,
    );
  }
}

class _FakeServerClient implements ServerFieldMapClient {
  _FakeServerClient({
    this.shouldThrow = false,
    this.suggestions = const [],
  });

  final bool shouldThrow;
  final List<ServerFieldSuggestion> suggestions;
  ServerFieldMapPayload? lastPayload;
  int calls = 0;

  @override
  Future<List<ServerFieldSuggestion>> mapRedacted(
    ServerFieldMapPayload payload,
  ) async {
    calls++;
    lastPayload = payload;
    if (shouldThrow) {
      throw StateError('server unavailable');
    }
    return suggestions;
  }
}

class _ThrowingPiiFilter extends PiiFilter {
  @override
  PiiRedaction redact(String text, {Patient? patient}) {
    throw const PiiFilterException('Fallo simulado del filtro PII');
  }
}

String _repoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 8; i++) {
    if (File(p.join(dir.path, 'Makefile')).existsSync()) return dir.path;
    dir = dir.parent;
  }
  return Directory.current.path;
}

NoteFragment _frag(String id, String text, int order) {
  final now = DateTime.utc(2026, 12, 7);
  return NoteFragment(
    id: id,
    noteId: 'note-216',
    text: text,
    source: NoteFragmentSource.manual,
    orderIndex: order,
    revision: 1,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  late TemplateVersion soap;

  setUpAll(() {
    final seed = jsonDecode(
      File(p.join(_repoRoot(), 'packages/contracts/fixtures/dev-seed.json'))
          .readAsStringSync(),
    ) as Map<String, dynamic>;
    final templates =
        (seed['templates'] as List<dynamic>).cast<Map<String, dynamic>>();
    final soapTpl = templates.firstWhere((t) => t['slug'] == 'soap');
    soap = TemplateVersion.fromJson(
      Map<String, dynamic>.from((soapTpl['versions'] as List<dynamic>).first as Map),
    );
  });

  group('CascadeFragmentClassifier (#216)', () {
    test('plan Light sin DLC ni red usa solo heurístico', () async {
      final semantic = _FakeBackend(
        id: 'fake-semantic',
        capabilities: const {FieldMapCapability.semanticLocal},
      );
      final server = _FakeBackend(
        id: 'fake-server',
        capabilities: const {FieldMapCapability.server},
        requiresNetwork: true,
      );

      final classifier = CascadeFragmentClassifier(
        policy: const ClassifierPolicy(
          plan: AiPlan.light,
          platform: ClassifierPlatform.native,
          hasDlc: true,
          hasNetwork: true,
          serverConsent: true,
        ),
        semanticBackend: semantic,
        serverBackend: server,
      );

      final result = await classifier.classify(
        'Motivo de consulta: Control general\nPaciente refiere cansancio.',
        soap,
      );

      expect(result.executedTiers, [ClassifierTier.heuristic]);
      expect(semantic.calls, 0);
      expect(server.calls, 0);
      expect(result.byField['motivo_consulta']?.value, 'Control general');
    });

    test('con DLC en nativo usa semántico y degrada a heurístico si falla',
        () async {
      final failingSemantic = _FakeBackend(
        id: 'fake-semantic',
        capabilities: const {FieldMapCapability.semanticLocal},
        shouldThrow: true,
      );

      final classifier = CascadeFragmentClassifier(
        policy: const ClassifierPolicy(
          plan: AiPlan.pro,
          platform: ClassifierPlatform.native,
          hasDlc: true,
        ),
        semanticBackend: failingSemantic,
      );

      final result = await classifier.classifyFragments(
        FieldMapRequest(
          fragments: [
            _frag('f0', 'Motivo de consulta: Dolor lumbar', 0),
            _frag('f1', 'Texto libre sin encabezado explícito', 1),
          ],
          template: soap,
        ),
      );

      expect(failingSemantic.calls, 1);
      expect(result.executedTiers, [ClassifierTier.heuristic]);
      expect(result.usedFallback, isTrue);
      expect(result.byField['motivo_consulta']?.value, 'Dolor lumbar');
    });

    test('con Plus, red y consentimiento envía solo texto seudonimizado y rehidrata',
        () async {
      final patient = Patient(
        id: 'pat-1',
        displayName: 'María Fernanda Gómez',
        documentNumber: 'V-19876543',
        phone: '+58 412 555 0199',
        createdAt: DateTime.utc(2026, 12, 1),
        updatedAt: DateTime.utc(2026, 12, 1),
      );

      final fakeClient = _FakeServerClient(
        suggestions: const [
          ServerFieldSuggestion(
            fieldKey: 'enfermedad_actual',
            value:
                'Paciente [PACIENTE_1] (doc [DOC_1]) refiere malestar desde ayer.',
            confidence: 0.91,
          ),
        ],
      );
      final serverBackend = ServerFieldMapBackend(client: fakeClient);

      final classifier = CascadeFragmentClassifier(
        policy: const ClassifierPolicy(
          plan: AiPlan.plus,
          platform: ClassifierPlatform.native,
          hasNetwork: true,
          serverConsent: true,
        ),
        serverBackend: serverBackend,
      );

      final result = await classifier.classifyFragments(
        FieldMapRequest(
          fragments: [
            _frag('f0', 'TA: 120/80 mmHg', 0),
            _frag(
              'f1',
              'Paciente María Fernanda Gómez (doc V-19876543) acude acompañada de su hija.',
              1,
            ),
          ],
          template: soap,
          patient: patient,
        ),
      );

      expect(fakeClient.calls, 1);
      final sent = fakeClient.lastPayload!.redactedText;
      expect(sent, isNot(contains('María Fernanda Gómez')));
      expect(sent, isNot(contains('V-19876543')));
      expect(sent, contains('[PACIENTE_1]'));
      expect(sent, contains('[DOC_1]'));

      // Rehidratado localmente para la UI.
      expect(
        result.byField['enfermedad_actual']?.value,
        contains('María Fernanda Gómez'),
      );
      expect(result.executedTiers, [
        ClassifierTier.heuristic,
        ClassifierTier.server,
      ]);
    });

    test('bloquea llamada al servidor si el filtro PII falla (fail-closed)',
        () async {
      final fakeClient = _FakeServerClient();
      final serverBackend = ServerFieldMapBackend(
        client: fakeClient,
        piiFilter: _ThrowingPiiFilter(),
      );

      final classifier = CascadeFragmentClassifier(
        policy: const ClassifierPolicy(
          plan: AiPlan.plus,
          platform: ClassifierPlatform.web,
          hasNetwork: true,
          serverConsent: true,
        ),
        serverBackend: serverBackend,
      );

      final result = await classifier.classify(
        'TA: 120/80 mmHg\nTexto adicional sin asignar.',
        soap,
      );

      expect(fakeClient.calls, 0);
      expect(result.usedFallback, isTrue);
      expect(result.needsReview, isTrue);
    });

    test('PWA nunca intenta cargar DLC/ONNX y degrada a heurístico con needsReview si falla el servidor',
        () async {
      final semantic = _FakeBackend(
        id: 'fake-semantic',
        capabilities: const {FieldMapCapability.semanticLocal},
      );
      final failingClient = _FakeServerClient(shouldThrow: true);
      final serverBackend = ServerFieldMapBackend(client: failingClient);

      final classifier = CascadeFragmentClassifier(
        policy: const ClassifierPolicy(
          plan: AiPlan.plus,
          platform: ClassifierPlatform.web,
          hasDlc: true, // Incluso si llegase true, PWA no debe tocar DLC.
          hasNetwork: true,
          serverConsent: true,
        ),
        semanticBackend: semantic,
        serverBackend: serverBackend,
      );

      final result = await classifier.classifyFragments(
        FieldMapRequest(
          fragments: [
            _frag('f0', 'TA: 120/80 mmHg', 0),
            _frag('f1', 'Acude acompañada de su familiar para control.', 1),
          ],
          template: soap,
        ),
      );

      expect(semantic.calls, 0);
      expect(failingClient.calls, 1);
      expect(result.executedTiers, [ClassifierTier.heuristic]);
      expect(result.usedFallback, isTrue);
      expect(result.needsReview, isTrue);
      expect(result.byField['ta_sistolica']?.value, 120);
      expect(result.byField['ta_sistolica']?.needsReview, isTrue);
    });
  });
}
