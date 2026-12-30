import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/platform/platforms.dart';
import 'package:mednexo/templates/models/field_definition.dart';
import 'package:mednexo/templates/models/field_type.dart';
import 'package:mednexo/templates/models/note_fragment.dart';
import 'package:mednexo/templates/models/template_models.dart';

void main() {
  TemplateVersion sampleTemplate() => TemplateVersion(
        id: 'soap-v1',
        templateId: 'soap',
        version: 1,
        title: 'SOAP',
        fields: const [
          FieldDefinition(
            key: 'subjetivo',
            label: 'Subjetivo',
            type: FieldType.multiline,
            order: 0,
          ),
        ],
        createdAt: DateTime.utc(2026, 12, 23),
      );

  group('CapabilityRegistry por plataforma (#268)', () {
    test('nativo prioriza local/DLC y hace fallback a servidor solo con Plus + red + consentimiento',
        () async {
      final telemetry = <AiExecutionTelemetry>[];
      final registry = CapabilityRegistry(
        platformName: 'native',
        capabilities: PlatformCapabilities.native,
        ocrBackends: [
          _FakeOcrBackend(kind: AiBackendKind.localOnDevice, shouldFail: true),
          _FakeOcrBackend(
            kind: AiBackendKind.server,
            requiresNetwork: true,
            outputText: 'OCR servidor',
          ),
        ],
        onTelemetry: telemetry.add,
      );

      expect(registry.localAi, isTrue);
      expect(registry.dlc, isTrue);

      // Sin Plus ni consentimiento, si local falla no puede saltar a servidor
      await expectLater(
        registry.runOcr(const OcrRequest(filePath: '/tmp/a.jpg')),
        throwsA(isA<AiBackendException>()),
      );
      expect(telemetry.last.succeeded, isFalse);

      // Con Plus + red + consentimiento, hace fallback a servidor y registra telemetría PII-free
      final out = await registry.runOcr(
        const OcrRequest(filePath: '/tmp/a.jpg'),
        context: const AiExecutionContext(
          hasNetwork: true,
          hasServerConsent: true,
          hasPlusPlan: true,
        ),
      );

      expect(out.text, 'OCR servidor');
      expect(out.backendKind, AiBackendKind.server);
      expect(telemetry.last.succeeded, isTrue);
      expect(telemetry.last.usedFallback, isTrue);
      expect(telemetry.last.backendKind, AiBackendKind.server);
      expect(telemetry.last.platform, 'native');

      final json = telemetry.last.toJson();
      expect(json.keys, containsAll(['operation', 'backend_kind', 'platform', 'latency_ms', 'succeeded', 'used_fallback']));
      expect(json.toString(), isNot(contains('OCR servidor')));
    });

    test('PWA rechaza/filtra backends locales (ML Kit/sherpa/ONNX) y usa servidor -> heurístico',
        () async {
      final telemetry = <AiExecutionTelemetry>[];
      final registry = CapabilityRegistry(
        platformName: 'web',
        capabilities: PlatformCapabilities.web,
        ocrBackends: [
          _FakeOcrBackend(kind: AiBackendKind.localOnDevice, outputText: 'PROHIBIDO'),
          _FakeOcrBackend(
            kind: AiBackendKind.server,
            requiresNetwork: true,
            outputText: 'OCR PWA server',
          ),
        ],
        asrBackends: [
          _FakeAsrBackend(kind: AiBackendKind.localOnDevice, outputText: 'PROHIBIDO'),
          _FakeAsrBackend(
            kind: AiBackendKind.server,
            requiresNetwork: true,
            outputText: 'ASR PWA server',
          ),
        ],
        fieldMapBackends: [
          _FakeFieldMapBackend(
            capabilities: const {FieldMapCapability.semanticLocal},
            requiresNetwork: false,
            shouldFail: false,
          ),
          _FakeFieldMapBackend(
            capabilities: const {FieldMapCapability.server},
            requiresNetwork: true,
            shouldFail: true,
          ),
          const HeuristicFieldMapBackend(),
        ],
        onTelemetry: telemetry.add,
      );

      expect(registry.localAi, isFalse);
      expect(registry.dlc, isFalse);
      expect(registry.serverAi, isTrue);
      expect(registry.cloudSync, isTrue);

      // Ningún backend local sobrevive en PWA
      expect(
        registry.registeredOcrBackends.every((b) => !b.kind.isLocalModel),
        isTrue,
      );
      expect(
        registry.registeredAsrBackends.every((b) => !b.kind.isLocalModel),
        isTrue,
      );

      // OCR en PWA usa servidor cuando hay red + consentimiento
      final ocrOut = await registry.runOcr(
        const OcrRequest(),
        context: const AiExecutionContext(
          hasNetwork: true,
          hasServerConsent: true,
        ),
      );
      expect(ocrOut.text, 'OCR PWA server');

      // FieldMap en PWA intenta servidor -> falla -> cae al heurístico local puro
      final mapOut = await registry.runFieldMap(
        FieldMapRequest(
          fragments: [
            NoteFragment(
              id: 'f1',
              noteId: 'n1',
              text: 'Subjetivo: fiebre de 38.5',
              orderIndex: 0,
              createdAt: DateTime.utc(2026, 12, 23),
              updatedAt: DateTime.utc(2026, 12, 23),
            ),
          ],
          template: sampleTemplate(),
        ),
        context: const AiExecutionContext(
          hasNetwork: true,
          hasServerConsent: true,
        ),
      );
      expect(mapOut.backendId, 'heuristic-v1');
      expect(telemetry.last.usedFallback, isTrue);
      expect(telemetry.last.backendKind, AiBackendKind.heuristic);
    });

    test('RAG sin backend disponible se abstiene de forma segura', () async {
      final registry = CapabilityRegistry(
        platformName: 'web',
        capabilities: PlatformCapabilities.web,
      );

      final ragOut = await registry.runRag(
        const RagQueryRequest(pseudonymizedQuery: 'dosis amoxicilina adulto'),
      );

      expect(ragOut.abstained, isTrue);
      expect(ragOut.snippets, isEmpty);
      expect(ragOut.backendKind, AiBackendKind.unavailable);
    });

    test('PlatformBackend expone CapabilityRegistry ya resuelto', () {
      final backend = createPlatformBackend();
      addTearDown(backend.clinicalStorage.dispose);

      expect(backend.capabilityRegistry, isNotNull);
      expect(backend.capabilityRegistry!.localAi, isTrue);
      expect(backend.capabilityRegistry!.dlc, isTrue);
    });

    test('grafo web de IA nunca importa ML Kit, sherpa_onnx, ONNX ni dart:io',
        () async {
      const files = [
        'lib/platform/ai/ai_backends.dart',
        'lib/platform/ai/capability_registry.dart',
        'lib/platform/ai/ai_backend_factory_web.dart',
      ];
      const forbidden = [
        'dart:io',
        'dart:ffi',
        'google_mlkit',
        'sherpa_onnx',
        'onnx',
      ];
      for (final path in files) {
        final directives = (await File(path).readAsLines())
            .where((l) {
              final t = l.trim();
              return t.startsWith('import ') || t.startsWith('export ');
            })
            .join('\n');
        for (final token in forbidden) {
          expect(
            directives,
            isNot(contains(token)),
            reason: '$path no debe importar $token',
          );
        }
      }
    });
  });
}

class _FakeOcrBackend implements OcrBackend {
  _FakeOcrBackend({
    required this.kind,
    this.requiresNetwork = false,
    this.outputText = 'ok',
    this.shouldFail = false,
  });

  @override
  final AiBackendKind kind;
  @override
  final bool requiresNetwork;
  final String outputText;
  final bool shouldFail;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<OcrOutput> recognize(OcrRequest request) async {
    if (shouldFail) throw StateError('ocr failed');
    return OcrOutput(
      text: outputText,
      backendKind: kind,
      latencyMs: 12,
      page: request.page,
    );
  }

  @override
  Future<void> dispose() async {}
}

class _FakeAsrBackend implements AsrBackend {
  _FakeAsrBackend({
    required this.kind,
    this.requiresNetwork = false,
    this.outputText = 'ok',
  });

  @override
  final AiBackendKind kind;
  @override
  final bool requiresNetwork;
  final String outputText;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<AsrOutput> transcribe(AsrRequest request) async => AsrOutput(
        text: outputText,
        backendKind: kind,
        latencyMs: 25,
      );

  @override
  Future<void> dispose() async {}
}

class _FakeFieldMapBackend implements FieldMapBackend {
  _FakeFieldMapBackend({
    required this.capabilities,
    required this.requiresNetwork,
    required this.shouldFail,
  });

  @override
  String get id => 'fake-fieldmap';

  @override
  final Set<FieldMapCapability> capabilities;

  @override
  final bool requiresNetwork;

  final bool shouldFail;

  @override
  Future<FieldMapResult> map(FieldMapRequest request) async {
    if (shouldFail) throw StateError('server down');
    return const FieldMapResult(
      suggestions: [],
      unmappedFragments: [],
      latencyUs: 100,
      backendId: 'fake-fieldmap',
    );
  }
}
