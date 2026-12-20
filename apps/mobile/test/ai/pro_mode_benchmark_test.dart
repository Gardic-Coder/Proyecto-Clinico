import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/ai/dlc/dlc_manager.dart';
import 'package:mednexo/ai/rag/offline_rag_engine.dart';
import 'package:mednexo/api/api_client.dart';
import 'package:mednexo/features/notebook/smart_notepad_controller.dart';
import 'package:mednexo/templates/models/field_type.dart';
import 'package:mednexo/templates/models/note_models.dart';
import 'package:mednexo/templates/models/template_models.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

TemplateVersion _loadAssetTemplate(String fileName) {
  final raw = File('assets/templates/$fileName').readAsStringSync();
  return Template.fromJsonString(raw).activeVersion!;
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

  final hasArtifacts = Platform.isLinux &&
      File(modelPath).existsSync() &&
      File(tokPath).existsSync() &&
      File(ragDbPath).existsSync() &&
      File(manifestPath).existsSync() &&
      File(ortLibPath).existsSync();

  group(
    'Benchmark extenso Modo Pro (ONNX e5-small + rag_ligero.db real)',
    () {
      late Directory tmpBase;
      late OfflineRagEngine engine;
      late DlcManager dlc;

      setUpAll(() async {
        SharedPreferences.setMockInitialValues({});
        tmpBase = await Directory.systemTemp.createTemp('mednexo_pro_bench_');
        final verDir = Directory(p.join(tmpBase.path, 'models', 'rag', '0.1.0'));
        await verDir.create(recursive: true);
        await Link(p.join(verDir.path, 'rag_ligero.db')).create(ragDbPath);
        await Link(p.join(verDir.path, 'model_qint8_avx512_vnni.onnx'))
            .create(modelPath);
        await Link(p.join(verDir.path, 'tokenizer.json')).create(tokPath);
        await Link(p.join(verDir.path, 'manifest.json')).create(manifestPath);

        dlc = DlcManager(
          api: ApiClient(baseUrl: 'https://mednexo-api.gardic-coder.dev'),
          baseDirectoryProvider: () async => tmpBase,
        );
        await dlc.initialize();
        expect(dlc.isProActive, isTrue);

        engine = OfflineRagEngine(
          dlcManager: dlc,
          onnxLibraryPath: ortLibPath,
        );
      });

      tearDownAll(() async {
        await engine.unload();
        if (tmpBase.existsSync()) {
          await tmpBase.delete(recursive: true);
        }
      });

      test('1. Mapeo semántico de prosa clínica sin encabezados + aprendizaje',
          () async {
        final ingresoTpl = _loadAssetTemplate('ingreso.json');
        final backend = engine.activeFieldMapBackend();
        expect(backend, isA<SemanticFieldMapBackend>());

        final controller = SmartNotepadController(
          template: ingresoTpl,
          initialText: '''
Sensación de falta de aire progresiva al caminar dos cuadras y opresión en el pecho.
Operado de vesícula hace diez años; alérgico a penicilinas.
Su madre sufrió infarto agudo de miocardio y su padre padece hipertensión.
Ruidos cardíacos rítmicos sin soplos, murmullo vesicular conservado en ambos campos.
Solicitar radiografía de tórax, hemograma completo y perfil lipídico.
''',
        );
        addTearDown(controller.dispose);

        await controller.runAutoMap(backend: backend);
        final sections = controller.buildOrderedDocumentSections();
        final summary = {
          for (final s in sections) s.label: s.body,
        };
        // ignore: avoid_print
        print('[PRO-MAP] Secciones mapeadas: ${summary.keys.toList()}');
        for (final entry in summary.entries) {
          // ignore: avoid_print
          print('  - ${entry.key}: ${entry.value}');
        }

        expect(sections.any((s) => s.label != 'Observaciones adicionales'),
            isTrue);
        expect(
          sections.where((s) => s.label == 'Observaciones adicionales'),
          isEmpty,
          reason:
              'Las frases clínicas sin encabezado deben clasificarse semánticamente sin quedar huérfanas.',
        );

        // Aprendizaje adaptativo con ancla de usuario (sin PII)
        await engine.recordUserVocabularyCorrection(
          templateId: ingresoTpl.templateId,
          fieldKey: 'examen_funcional',
          fragmentText:
              'Ortopnea de tres almohadas y disnea paroxística nocturna',
        );
        expect(
          engine.vocabularyStore.totalExamples,
          greaterThanOrEqualTo(1),
        );
      });

      test('2. Sugerencias CIE-10: directos, coloquiales, negaciones e inline',
          () async {
        final directQueries = [
          'neumonía adquirida en la comunidad',
          'hipertensión arterial',
          'diabetes mellitus tipo 2',
          'infección de vías urinarias',
        ];
        for (final q in directQueries) {
          final hits = await engine.suggestCie10(q, topK: 5);
          // ignore: avoid_print
          print(
              '[PRO-CIE10 directo] "$q" -> ${hits.map((h) => '${h.code}:${h.description}').take(2).toList()}');
          expect(hits, isNotEmpty, reason: 'Debe sugerir CIE-10 para "$q"');
        }

        final colloquialQueries = [
          'azúcar alta en sangre',
          'dolor de cabeza intenso',
          'falta de aire',
          'presión arterial elevada',
        ];
        for (final q in colloquialQueries) {
          final hits = await engine.suggestCie10(q, topK: 5);
          // ignore: avoid_print
          print(
              '[PRO-CIE10 coloquial] "$q" -> ${hits.map((h) => '${h.code}:${h.description}').take(2).toList()}');
          expect(hits, isNotEmpty,
              reason: 'Debe resolver término coloquial "$q"');
        }

        // Negación clínica estricta
        final negated = await engine.suggestCie10(
          'niega fiebre, sin disnea, descarta neumonía',
          topK: 5,
        );
        // ignore: avoid_print
        print('[PRO-CIE10 negación] hits=${negated.length}');
        expect(negated, isEmpty,
            reason: 'No debe sugerir códigos para hallazgos negados.');

        // Subrayado inline puntual estilo Word
        const clinicalParagraph =
            'Paciente con hipertensión arterial e insuficiencia cardíaca, '
            'presenta tos y disnea en reposo. Niega diabetes mellitus y niega fiebre.';
        final inlineHits = await engine.findCie10TermsInText(clinicalParagraph);
        // ignore: avoid_print
        print(
            '[PRO-CIE10 inline] hits=${inlineHits.map((h) => '"${h.term}"->${h.suggestions.first.code}').toList()}');
        expect(inlineHits, isNotEmpty);
        for (final h in inlineHits) {
          expect(h.term.length, lessThanOrEqualTo(45),
              reason: 'Cada subrayado azul debe ser un término puntual.');
          expect(h.term.toLowerCase(), isNot(contains('diabetes')),
              reason: 'No debe subrayar términos negados.');
          expect(h.term.toLowerCase(), isNot(contains('fiebre')),
              reason: 'No debe subrayar términos negados.');
        }
      });

      test('3. Consultas RAG clínico: citas válidas y abstención estricta',
          () async {
        final clinicalQuestions = [
          'manejo inicial de crisis hipertensiva urgencia y emergencia',
          'diagnóstico y tratamiento de neumonía adquirida en la comunidad',
          'criterios diagnósticos de diabetes mellitus y cetoacidosis',
          'síndrome coronario agudo antiagregación y troponina',
        ];
        for (final q in clinicalQuestions) {
          final res = await engine.queryClinicalRag(q);
          // ignore: avoid_print
          print(
              '[PRO-RAG] "$q" -> abstained=${res.abstained} citations=${res.citations.length} topCosine=${res.citations.isNotEmpty ? res.citations.first.cosine.toStringAsFixed(3) : "-"}');
          expect(res.abstained, isFalse,
              reason: 'Consulta clínica cubierta no debe abstenerse: "$q"');
          expect(res.citations, isNotEmpty);
        }

        final outOfDomain = [
          'receta tradicional para preparar paella valenciana',
          'cotización actual del dólar y bitcoin en bolsa',
        ];
        for (final q in outOfDomain) {
          final res = await engine.queryClinicalRag(q);
          // ignore: avoid_print
          print(
              '[PRO-RAG abstención] "$q" -> abstained=${res.abstained} citations=${res.citations.length}');
          expect(res.abstained, isTrue,
              reason: 'Debe abstenerse estrictamente ante "$q"');
        }
      });

      test('4. Relación entre historias del mismo paciente (ranking clínico)',
          () async {
        final now = DateTime.now().toUtc();
        Note makeNote(String id, String patientId, String title, String val) {
          return Note(
            id: id,
            patientId: patientId,
            templateId: 'tpl-ingreso',
            templateVersion: 1,
            contractVersion: 1,
            title: title,
            status: NoteStatus.finalized,
            values: [
              NoteFieldValue(
                fieldKey: 'enfermedad_actual',
                fieldType: FieldType.multiline,
                value: val,
              ),
            ],
            createdAt: now,
            updatedAt: now,
          );
        }

        final patientANotes = [
          makeNote(
            'n-a1',
            'patient-A',
            'Ingreso por insuficiencia cardíaca descompensada',
            'Paciente con disnea paroxística nocturna, ortopnea y edema maleolar bilateral.',
          ),
          makeNote(
            'n-a2',
            'patient-A',
            'Control cardiológico HTA e IC',
            'Ajuste de furosemida y enalapril por congestión pulmonar leve y disnea de esfuerzo.',
          ),
          makeNote(
            'n-a3',
            'patient-A',
            'Consulta traumatología esguince tobillo',
            'Torcedura de tobillo derecho jugando fútbol, edema lateral, radiografía sin fractura.',
          ),
          makeNote(
            'n-a4',
            'patient-A',
            'Dermatología dermatitis de contacto',
            'Lesiones eritematosas pruriginosas en antebrazo tras contacto con detergente.',
          ),
        ];

        final related = await engine.findRelatedPatientNotes(
          queryText:
              'Paciente consulta nuevamente por disnea progresiva, ortopnea y edema en piernas por descompensación cardíaca.',
          pastNotes: patientANotes,
        );

        // ignore: avoid_print
        print(
            '[PRO-HISTORIAL] relacionados=${related.map((r) => '${r.note.id}:${r.score.toStringAsFixed(3)}').toList()}');

        expect(related, isNotEmpty);
        expect(
          {'n-a1', 'n-a2'}.contains(related.first.note.id),
          isTrue,
          reason:
              'La nota más relacionada debe ser una de cardiología/IC, no trauma/dermato.',
        );
      });
    },
    skip: !hasArtifacts
        ? 'Artefactos locales del DLC (ONNX + rag_ligero.db) no disponibles.'
        : null,
  );
}
