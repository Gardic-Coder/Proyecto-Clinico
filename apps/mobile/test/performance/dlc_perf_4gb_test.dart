import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/ai/dlc/dlc_manager.dart';
import 'package:mednexo/ai/field_mapping.dart';
import 'package:mednexo/ai/rag/offline_rag_engine.dart';
import 'package:mednexo/api/api_client.dart';
import 'package:mednexo/patients/models/patient.dart';
import 'package:mednexo/platform/platform_capabilities.dart';
import 'package:mednexo/templates/models/field_type.dart';
import 'package:mednexo/templates/models/note_fragment.dart';
import 'package:mednexo/templates/models/note_models.dart';
import 'package:mednexo/templates/models/template_models.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

TemplateVersion _loadAssetTemplate(String fileName) {
  final raw = File('assets/templates/$fileName').readAsStringSync();
  return Template.fromJsonString(raw).activeVersion!;
}

double _percentileMs(List<int> micros, double q) {
  final sorted = List<int>.of(micros)..sort();
  final idx = ((sorted.length - 1) * q).round().clamp(0, sorted.length - 1);
  return sorted[idx] / 1000.0;
}

void main() {
  const baseDir =
      '/home/gardic/Documentos/GitHub/Proyecto/Proyecto-Clinico/infra/models';
  const modelPath =
      '$baseDir/embeddings/mobile/onnx/model_qint8_avx512_vnni.onnx';
  const tokPath = '$baseDir/embeddings/mobile/onnx/tokenizer.json';
  const ragDbPath = '$baseDir/rag/v0.1.0/05_release/v0.1.0/rag_ligero.db';
  const manifestPath = '$baseDir/rag/v0.1.0/05_release/v0.1.0/manifest.json';
  const ortLibPath =
      '/home/gardic/.pub-cache/hosted/pub.dev/sherpa_onnx_linux-2.0.3/linux/x64/libonnxruntime.so';

  final hasRealDlcArtifacts = Platform.isLinux &&
      File(modelPath).existsSync() &&
      File(tokPath).existsSync() &&
      File(ragDbPath).existsSync() &&
      File(manifestPath).existsSync() &&
      File(ortLibPath).existsSync();

  group('Validación de rendimiento y RAM del DLC en 4 GB (#245)', () {
    test('PWA no habilita DLC ni carga modelos locales', () {
      const web = PlatformCapabilities.web;
      expect(web.dlc, isFalse);
      expect(web.localAi, isFalse);
      expect(web.localDb, isFalse);
    });

    test(
      'cold start, RAM pico, mapeo semántico (20 páginas) y cruce de 50 notas previas con DLC real',
      () async {
        SharedPreferences.setMockInitialValues({});
        final tmpBase =
            await Directory.systemTemp.createTemp('mednexo_dlc_4gb_');
        addTearDown(() async {
          if (tmpBase.existsSync()) {
            await tmpBase.delete(recursive: true);
          }
        });

        final verDir = Directory(p.join(tmpBase.path, 'models', 'rag', '0.1.0'));
        await verDir.create(recursive: true);
        await Link(p.join(verDir.path, 'rag_ligero.db')).create(ragDbPath);
        await Link(p.join(verDir.path, 'model_qint8_avx512_vnni.onnx'))
            .create(modelPath);
        await Link(p.join(verDir.path, 'tokenizer.json')).create(tokPath);
        await Link(p.join(verDir.path, 'manifest.json')).create(manifestPath);

        final dlc = DlcManager(
          api: ApiClient(baseUrl: 'https://mednexo-api.gardic-coder.dev'),
          baseDirectoryProvider: () async => tmpBase,
        );
        await dlc.initialize();
        expect(dlc.isProActive, isTrue);

        final engine = OfflineRagEngine(
          dlcManager: dlc,
          onnxLibraryPath: ortLibPath,
        );
        addTearDown(() => engine.unload());

        final rssBeforeLoad = ProcessInfo.currentRss;
        final coldStartSw = Stopwatch()..start();
        final ready = await engine.ensureReady();
        coldStartSw.stop();
        final rssAfterLoad = ProcessInfo.currentRss;

        expect(ready, isTrue);
        final coldStartMs = coldStartSw.elapsedMilliseconds;

        // 1. Consultas semánticas CIE-10 (p95 <= 300 ms en perfil, margen CI JIT).
        final queryUs = <int>[];
        for (final q in const [
          'hipertensión arterial',
          'neumonía adquirida en la comunidad',
          'diabetes mellitus tipo 2',
          'cefalea tensional',
          'infección de vías urinarias',
        ]) {
          final sw = Stopwatch()..start();
          final hits = await engine.suggestCie10(q, topK: 5);
          sw.stop();
          expect(hits, isNotEmpty);
          queryUs.add(sw.elapsedMicroseconds);
        }
        final queryP95Ms = _percentileMs(queryUs, 0.95);

        // 2. Mapeo semántico sobre 20 fragmentos (simulando 20 páginas/bloques).
        final ingresoTpl = _loadAssetTemplate('ingreso.json');
        final backend = engine.activeFieldMapBackend();
        final now = DateTime.utc(2026, 12, 7);
        final twentyPageFragments = List<NoteFragment>.generate(
          20,
          (i) => NoteFragment(
            id: 'dlc-frag-$i',
            noteId: 'note-dlc-20p',
            text: switch (i % 5) {
              0 => 'TA 138/84 mmHg, FC 78 lpm, SatO2 97%.',
              1 => 'Disnea progresiva de medianos esfuerzos desde hace una semana.',
              2 => 'Antecedente quirúrgico de apendicectomía hace 12 años.',
              3 => 'Murmullo vesicular conservado sin agregados en ambos campos.',
              _ => 'Solicitar hemograma completo, química sanguínea y ECG.',
            },
            source: NoteFragmentSource.ocr,
            orderIndex: i,
            revision: 1,
            createdAt: now,
            updatedAt: now,
          ),
        );

        final mapSw = Stopwatch()..start();
        final mapRes = await backend.map(
          FieldMapRequest(fragments: twentyPageFragments, template: ingresoTpl),
        );
        mapSw.stop();
        expect(mapRes.suggestions, isNotEmpty);

        // 3. Cruce semántico contra 50 notas previas del mismo paciente.
        final pastNotes = List<Note>.generate(
          50,
          (i) => Note(
            id: 'past-note-$i',
            patientId: kPlaceholderPatientId,
            templateId: ingresoTpl.templateId,
            templateVersion: ingresoTpl.version,
            contractVersion: kNoteContractVersion,
            title: 'Consulta previa #$i',
            status: NoteStatus.finalized,
            values: [
              NoteFieldValue(
                fieldKey: 'motivo_consulta',
                fieldType: FieldType.multiline,
                value: i == 17
                    ? 'Disnea progresiva con ortopnea e hipertensión arterial descompensada'
                    : 'Control rutinario #$i sin intercurrencias agudas.',
                source: NoteValueSource.manual,
              ),
            ],
            createdAt: now.subtract(Duration(days: i + 1)),
            updatedAt: now.subtract(Duration(days: i + 1)),
          ),
        );

        final historySw = Stopwatch()..start();
        final related = await engine.findRelatedPatientNotes(
          queryText: 'Disnea progresiva e hipertensión descompensada',
          pastNotes: pastNotes,
          topK: 5,
        );
        historySw.stop();
        expect(related, isNotEmpty);

        final rssPeak = ProcessInfo.currentRss;
        final rssLoadMb = (rssAfterLoad - rssBeforeLoad) / (1024 * 1024);
        final rssPeakMb = rssPeak / (1024 * 1024);

        // ignore: avoid_print
        print('[dlc-4gb-245] coldStart=${coldStartMs}ms '
            'queryP95=${queryP95Ms.toStringAsFixed(1)}ms '
            'map20Pages=${mapSw.elapsedMilliseconds}ms '
            'crossRef50Notes=${historySw.elapsedMilliseconds}ms '
            'rssLoadDelta=${rssLoadMb.toStringAsFixed(1)}MB '
            'rssPeak=${rssPeakMb.toStringAsFixed(1)}MB');

        // Presupuesto E6-11 / #235: cold start <= 3 s, RAM pico <= 650 MB.
        expect(coldStartMs, lessThanOrEqualTo(3000));
        expect(rssPeakMb, lessThanOrEqualTo(650.0));
      },
      skip: !hasRealDlcArtifacts
          ? 'Artefactos ONNX/RAG no presentes en este entorno CI'
          : false,
    );
  });
}
