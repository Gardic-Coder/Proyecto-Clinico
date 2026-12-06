import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/ai/ingestion/ingestion_extractors.dart';
import 'package:mednexo/ai/ingestion/ingestion_models.dart';
import 'package:mednexo/ai/ingestion/ingestion_orchestrator.dart';
import 'package:mednexo/ai/pii_filter.dart';
import 'package:mednexo/features/import/document_importer.dart';
import 'package:mednexo/geometry/normalized_bbox.dart';
import 'package:mednexo/templates/models/note_fragment.dart';
import 'package:mednexo/templates/models/template_models.dart';
import 'package:path/path.dart' as p;

void main() {
  late TemplateVersion template;

  setUpAll(() {
    final seed = jsonDecode(
      File(p.join(_repoRoot(), 'packages/contracts/fixtures/dev-seed.json'))
          .readAsStringSync(),
    ) as Map<String, dynamic>;
    final templates =
        (seed['templates'] as List<dynamic>).cast<Map<String, dynamic>>();
    final soap = templates.firstWhere((t) => t['slug'] == 'soap');
    template = TemplateVersion.fromJson(
      Map<String, dynamic>.from(
        (soap['versions'] as List<dynamic>).first as Map,
      ),
    );
  });

  group('Orquestador de ingesta (#213)', () {
    test('las 5 fuentes producen el mismo contrato de fragmentos', () async {
      final importer = DocumentImporter();
      final docx = File(
        p.join(_repoRoot(), 'apps/mobile/test/fixtures/import/sample.docx'),
      ).readAsBytesSync();
      final orchestrator = IngestionOrchestrator(
        extractors: [
          const ManualIngestionExtractor(),
          _ocrExtractor(),
          _asrExtractor(),
          DocumentIngestionExtractor(importer: importer),
        ],
      );

      final results = <IngestionResult>[
        await orchestrator.run(
          IngestionRequest(
            jobId: 'camera-1',
            source: IngestionSource.camera,
            imagePaths: const ['a.jpg', 'b.jpg'],
          ),
        ),
        await orchestrator.run(
          IngestionRequest(
            jobId: 'train-1',
            source: IngestionSource.pageTrain,
            imagePaths: const ['p1.jpg', 'p2.jpg', 'p3.jpg'],
          ),
        ),
        await orchestrator.run(
          IngestionRequest(
            jobId: 'asr-1',
            source: IngestionSource.dictation,
            audioPath: 'nota.wav',
          ),
        ),
        await orchestrator.run(
          IngestionRequest(
            jobId: 'doc-1',
            source: IngestionSource.document,
            fileName: 'sample.docx',
            documentBytes: docx,
          ),
        ),
        await orchestrator.run(
          IngestionRequest(
            jobId: 'manual-1',
            source: IngestionSource.manual,
            text: 'Motivo de consulta: control anual',
          ),
        ),
      ];

      for (final result in results) {
        expect(result.isDone, isTrue, reason: '${result.request.source}');
        expect(result.fragments, isNotEmpty);
        expect(result.egress, isNotNull);
        for (var i = 0; i < result.fragments.length; i++) {
          final fragment = result.fragments[i];
          expect(fragment.id, startsWith('${result.request.jobId}-frag-'));
          expect(fragment.noteId, result.request.jobId);
          expect(fragment.orderIndex, i);
          expect(fragment.text.trim(), isNotEmpty);
          expect(fragment.startOffset, isNotNull);
          expect(fragment.endOffset, isNotNull);
        }
      }

      expect(results[0].fragments.first.source, NoteFragmentSource.ocr);
      expect(results[1].fragments.first.source, NoteFragmentSource.ocr);
      expect(results[2].fragments.first.source, NoteFragmentSource.asr);
      expect(results[3].fragments.first.source, NoteFragmentSource.docxImport);
      expect(results[4].fragments.first.source, NoteFragmentSource.manual);
    });

    test('el filtro PII se aplica una sola vez y el egress va redactado',
        () async {
      var redactions = 0;
      final orchestrator = IngestionOrchestrator(
        extractors: const [ManualIngestionExtractor()],
        redact: (text, {patient}) {
          redactions++;
          return PiiFilter().redact(text, patient: patient);
        },
      );

      final result = await orchestrator.run(
        const IngestionRequest(
          jobId: 'pii-1',
          source: IngestionSource.manual,
          text: 'Paciente Ana Pérez, cédula V-12345678, correo ana@correo.com.',
        ),
      );

      expect(redactions, 1);
      expect(result.isDone, isTrue);
      expect(result.egress!.text, isNot(contains('Ana Pérez')));
      expect(result.egress!.text, isNot(contains('V-12345678')));
      expect(result.egress!.text, isNot(contains('ana@correo.com')));
      expect(result.egress!.mapping, isNotEmpty);
      // El fragmento local conserva el texto clínico para la libreta.
      expect(result.fragments.first.text, contains('Ana Pérez'));

      final telemetry = jsonEncode(result.telemetry.toJson());
      expect(telemetry, isNot(contains('Ana')));
      expect(telemetry, isNot(contains('12345678')));
      expect(telemetry, isNot(contains('correo.com')));
    });

    test('cancelar no produce fragmentos y el reintento reutiliza IDs',
        () async {
      var cancel = true;
      final orchestrator = IngestionOrchestrator(
        extractors: [_ocrExtractor()],
      );

      final cancelled = await orchestrator.run(
        IngestionRequest(
          jobId: 'cancel-1',
          source: IngestionSource.camera,
          imagePaths: const ['a.jpg'],
          isCancelled: () => cancel,
        ),
      );
      final cancelled2 = await orchestrator.run(
        IngestionRequest(
          jobId: 'cancel-1',
          source: IngestionSource.camera,
          imagePaths: const ['a.jpg'],
          isCancelled: () => cancel,
        ),
      );
      expect(cancelled.status, IngestionStatus.cancelled);
      expect(cancelled.fragments, isEmpty);
      expect(cancelled2.fragments, isEmpty);

      cancel = false;
      final first = await orchestrator.run(
        IngestionRequest(
          jobId: 'cancel-1',
          source: IngestionSource.camera,
          imagePaths: const ['a.jpg'],
        ),
      );
      final retry = await orchestrator.run(
        IngestionRequest(
          jobId: 'cancel-1',
          source: IngestionSource.camera,
          imagePaths: const ['a.jpg'],
        ),
      );
      expect(first.isDone, isTrue);
      expect(retry.isDone, isTrue);
      expect(
        retry.fragments.map((f) => f.id).toList(),
        first.fragments.map((f) => f.id).toList(),
      );
      expect(retry.fragments.length, first.fragments.length);
    });

    test('reintento interno recupera un fallo transitorio sin duplicar',
        () async {
      var calls = 0;
      final extractor = OcrIngestionExtractor(
        id: 'flaky-ocr',
        capability: IngestionCapability.localOcr,
        recognize: (request, {required onProgress, required isCancelled}) async {
          calls++;
          if (calls == 1) {
            throw const IngestionException(
              'ocr_transient',
              'fallo transitorio',
              retryable: true,
            );
          }
          return const ExtractedSource(
            blocks: [ExtractedBlock(text: 'TA: 120/80 mmHg')],
            backendId: 'flaky-ocr',
          );
        },
      );
      final orchestrator = IngestionOrchestrator(
        extractors: [extractor],
        policy: const IngestionPolicy(maxAttempts: 3),
      );

      final result = await orchestrator.run(
        const IngestionRequest(
          jobId: 'retry-1',
          source: IngestionSource.camera,
          imagePaths: ['a.jpg'],
        ),
      );
      expect(result.isDone, isTrue);
      expect(result.telemetry.attempts, 2);
      expect(calls, 2);
      expect(result.fragments.length, 1);
    });

    test('PWA no intenta OCR local y exige consentimiento y TTL', () async {
      var localCalls = 0;
      var serverCalls = 0;
      final local = OcrIngestionExtractor(
        id: 'local-ocr',
        capability: IngestionCapability.localOcr,
        recognize: (request, {required onProgress, required isCancelled}) async {
          localCalls++;
          return const ExtractedSource(
            blocks: [ExtractedBlock(text: 'local')],
            backendId: 'local-ocr',
          );
        },
      );
      final server = OcrIngestionExtractor(
        id: 'server-ocr',
        capability: IngestionCapability.serverOcr,
        recognize: (request, {required onProgress, required isCancelled}) async {
          serverCalls++;
          return const ExtractedSource(
            blocks: [ExtractedBlock(text: 'texto del servidor')],
            backendId: 'server-ocr',
          );
        },
      );
      final orchestrator = IngestionOrchestrator(
        extractors: [local, server],
        policy: const IngestionPolicy(
          allowLocalMedia: false,
          allowServerMedia: true,
        ),
      );

      final noConsent = await orchestrator.run(
        const IngestionRequest(
          jobId: 'web-1',
          source: IngestionSource.camera,
          imagePaths: ['a.jpg'],
        ),
      );
      expect(noConsent.status, IngestionStatus.failed);
      expect(noConsent.errorCode, 'consent_required');
      expect(localCalls, 0);
      expect(serverCalls, 0);

      final noTtl = await orchestrator.run(
        const IngestionRequest(
          jobId: 'web-2',
          source: IngestionSource.camera,
          imagePaths: ['a.jpg'],
          consentToServerMedia: true,
        ),
      );
      expect(noTtl.errorCode, 'ttl_required');
      expect(serverCalls, 0);

      final ok = await orchestrator.run(
        const IngestionRequest(
          jobId: 'web-3',
          source: IngestionSource.camera,
          imagePaths: ['a.jpg'],
          consentToServerMedia: true,
          serverTtl: Duration(minutes: 5),
        ),
      );
      expect(ok.isDone, isTrue);
      expect(ok.telemetry.usedServer, isTrue);
      expect(ok.telemetry.backendId, 'server-ocr');
      expect(localCalls, 0);
      expect(serverCalls, 1);
    });

    test('integra el mapeo heurístico cuando hay plantilla', () async {
      final orchestrator = IngestionOrchestrator(
        extractors: const [ManualIngestionExtractor()],
      );
      final result = await orchestrator.run(
        IngestionRequest(
          jobId: 'map-1',
          source: IngestionSource.manual,
          text: 'Motivo de consulta: Control de presión arterial\n'
              'TA: 145/90 mmHg',
          template: template,
        ),
      );

      expect(result.isDone, isTrue);
      expect(result.fieldMap, isNotNull);
      expect(
        result.fieldMap!.byField['motivo_consulta']?.value,
        'Control de presión arterial',
      );
      expect(result.fieldMap!.byField['ta_sistolica']?.value, 145);
    });

    test('falla cerrado si el filtro PII falla', () async {
      final orchestrator = IngestionOrchestrator(
        extractors: const [ManualIngestionExtractor()],
        redact: (text, {patient}) => throw StateError('filtro roto'),
      );
      final result = await orchestrator.run(
        const IngestionRequest(
          jobId: 'fail-1',
          source: IngestionSource.manual,
          text: 'Paciente Ana Pérez',
        ),
      );
      expect(result.status, IngestionStatus.failed);
      expect(result.errorCode, 'pii_failed');
      expect(result.egress, isNull);
      expect(result.fragments, isEmpty);
    });

    test('emite progreso por etapas sin texto clínico', () async {
      final stages = <IngestionStage>[];
      final orchestrator = IngestionOrchestrator(
        extractors: const [ManualIngestionExtractor()],
      );
      final result = await orchestrator.run(
        IngestionRequest(
          jobId: 'progress-1',
          source: IngestionSource.manual,
          text: 'Motivo de consulta: control',
          template: template,
        ),
        onProgress: (progress) => stages.add(progress.stage),
      );

      expect(result.isDone, isTrue);
      expect(stages, contains(IngestionStage.extracting));
      expect(stages, contains(IngestionStage.normalizing));
      expect(stages, contains(IngestionStage.filtering));
      expect(stages, contains(IngestionStage.mapping));
      expect(stages.last, IngestionStage.done);
    });
  });
}

OcrIngestionExtractor _ocrExtractor() {
  return OcrIngestionExtractor(
    id: 'fake-local-ocr',
    capability: IngestionCapability.localOcr,
    recognize: (request, {required onProgress, required isCancelled}) async {
      if (isCancelled()) throw const IngestionCancelled();
      final blocks = <ExtractedBlock>[];
      for (var i = 0; i < request.imagePaths.length; i++) {
        blocks.add(
          ExtractedBlock(
            text: 'Página ${i + 1}: TA 120/80 mmHg',
            page: i,
            bbox: const NormalizedBBox(x: 0.1, y: 0.2, w: 0.6, h: 0.1),
            confidence: 0.93,
          ),
        );
      }
      onProgress(
        IngestionProgress(
          stage: IngestionStage.extracting,
          completed: blocks.length,
          total: blocks.length,
        ),
      );
      return ExtractedSource(
        blocks: blocks,
        backendId: 'fake-local-ocr',
        pageCount: request.imagePaths.length,
        engine: 'fake',
      );
    },
  );
}

AsrIngestionExtractor _asrExtractor() {
  return AsrIngestionExtractor(
    id: 'fake-local-asr',
    capability: IngestionCapability.localAsr,
    transcribe: (request, {required onProgress, required isCancelled}) async {
      if (isCancelled()) throw const IngestionCancelled();
      const blocks = [
        ExtractedBlock(text: 'Paciente: Ana Pérez'),
        ExtractedBlock(text: 'Motivo: control anual'),
      ];
      onProgress(
        const IngestionProgress(
          stage: IngestionStage.extracting,
          completed: 2,
          total: 2,
        ),
      );
      return const ExtractedSource(
        blocks: blocks,
        backendId: 'fake-local-asr',
        engine: 'fake',
      );
    },
  );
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
