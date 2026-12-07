import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/ai/field_mapping.dart';
import 'package:mednexo/design_system/design_system.dart';
import 'package:mednexo/features/capture/page_train/page_train_controller.dart';
import 'package:mednexo/features/capture/page_train/page_train_models.dart';
import 'package:mednexo/features/notebook/notepad_document_preview_screen.dart';
import 'package:mednexo/platform/export/pdf_exporter.dart';
import 'package:mednexo/platform/platform_capabilities.dart';
import 'package:mednexo/templates/models/field_type.dart';
import 'package:mednexo/templates/models/note_fragment.dart';
import 'package:mednexo/templates/models/template_models.dart';
import 'package:path/path.dart' as p;

class _StressPageOcrRunner extends PageOcrRunner {
  int active = 0;
  int maxConcurrent = 0;
  int processed = 0;
  Completer<void>? pauseGate;

  @override
  Future<PageOcrPageResult> recognize(
    PageTrainPage page, {
    required int pageIndex,
  }) async {
    active++;
    if (active > maxConcurrent) maxConcurrent = active;
    try {
      if (pauseGate != null && pageIndex == 5) {
        await pauseGate!.future;
      } else {
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      processed++;
      final frags = List<PageOcrFragment>.generate(
        10,
        (i) => PageOcrFragment(
          text: 'Página ${pageIndex + 1} · línea ${i + 1}: evolución estable TA 120/80 mmHg.',
          page: pageIndex,
          confidence: 0.92,
        ),
      );
      return PageOcrPageResult(
        page: pageIndex,
        name: page.name,
        text: frags.map((f) => f.text).join('\n'),
        fragments: frags,
        latencyMs: 2,
        engine: 'fake-stress',
        avgConfidence: 0.92,
      );
    } finally {
      active--;
    }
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

double _percentileMs(List<int> micros, double p) {
  final sorted = List<int>.of(micros)..sort();
  final idx = ((sorted.length - 1) * p).round().clamp(0, sorted.length - 1);
  return sorted[idx] / 1000.0;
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
      Map<String, dynamic>.from(
        (soapTpl['versions'] as List<dynamic>).first as Map,
      ),
    );
  });

  group('Rendimiento y memoria en 4 GB (#219)', () {
    test('200 fragmentos: mapeo heurístico dentro de presupuesto y sin fuga RSS',
        () async {
      final now = DateTime.utc(2026, 12, 7);
      final fragments = List<NoteFragment>.generate(
        200,
        (i) => NoteFragment(
          id: 'frag-$i',
          noteId: 'note-perf-200',
          text: switch (i % 4) {
            0 => 'Motivo de consulta: Control clínico periódico #$i',
            1 => 'TA: 124/78 mmHg. Paciente afebril, sin disnea.',
            2 => 'Enfermedad actual: Evolución favorable durante el seguimiento #$i.',
            _ => 'Conducta: Manejo ambulatorio y control en 15 días.',
          },
          source: NoteFragmentSource.ocr,
          orderIndex: i,
          revision: 1,
          createdAt: now,
          updatedAt: now,
        ),
      );

      const backend = HeuristicFieldMapBackend();
      // Warmup para excluir compilación JIT del Dart VM en modo debug.
      await backend.map(FieldMapRequest(fragments: fragments, template: soap));
      final rssBefore = ProcessInfo.currentRss;
      final latenciesUs = <int>[];
      for (var run = 0; run < 10; run++) {
        final res = await backend.map(
          FieldMapRequest(fragments: fragments, template: soap),
        );
        expect(res.suggestions, isNotEmpty);
        latenciesUs.add(res.latencyUs);
      }
      final rssAfter = ProcessInfo.currentRss;
      final deltaMb = (rssAfter - rssBefore) / (1024 * 1024);
      final p95Ms = _percentileMs(latenciesUs, 0.95);
      // ignore: avoid_print
      print('[perf-219] 200 fragmentos p95=${p95Ms.toStringAsFixed(2)} ms '
          'rssDelta=${deltaMb.toStringAsFixed(2)} MB');

      // En JIT debug (CI) 200 fragmentos deben mantenerse < 200 ms y sin fuga RSS.
      expect(p95Ms, lessThan(200.0));
      expect(deltaMb, lessThan(64.0));
    });

    test('20 páginas secuenciales en PageTrainController: concurrencia 1, cancelación y sin OOM',
        () async {
      final runner = _StressPageOcrRunner();
      final controller = PageTrainController(
        runner: runner,
        maxPages: 20,
      );

      final pages = List<PageTrainPage>.generate(
        20,
        (i) => PageTrainPage(
          id: 'page-$i',
          path: '/tmp/synthetic_page_$i.jpg',
          name: 'pagina_${i + 1}.jpg',
          owned: false,
        ),
      );
      final added = controller.addPages(pages);
      expect(added, 20);
      expect(controller.isFull, isTrue);

      final rssBefore = ProcessInfo.currentRss;
      await controller.process();
      final result = controller.result;
      final rssAfter = ProcessInfo.currentRss;
      final deltaMb = (rssAfter - rssBefore) / (1024 * 1024);
      // ignore: avoid_print
      print('[perf-219] 20 páginas maxConcurrent=${runner.maxConcurrent} '
          'totalFragments=${result?.fragments.length} rssDelta=${deltaMb.toStringAsFixed(2)} MB');

      expect(result, isNotNull);
      expect(runner.maxConcurrent, 1);
      expect(result!.pages.length, 20);
      expect(result.fragments.length, 200);
      expect(deltaMb, lessThan(64.0));
      controller.dispose();

      // Prueba de estabilidad al cancelar a mitad de un lote de 20 páginas.
      final cancelRunner = _StressPageOcrRunner()..pauseGate = Completer<void>();
      final cancelCtrl = PageTrainController(
        runner: cancelRunner,
        maxPages: 20,
      );
      cancelCtrl.addPages(pages);
      final runFuture = cancelCtrl.process();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      cancelCtrl.cancel();
      cancelRunner.pauseGate!.complete();
      await runFuture;
      final cancelledResult = cancelCtrl.result;

      expect(cancelledResult, isNull);
      expect(cancelCtrl.busy, isFalse);
      expect(cancelRunner.processed, lessThan(20));
      cancelCtrl.dispose();
    });

    testWidgets(
      'vista documento con 200 secciones: scroll, rotación y pausa/reanudación estables',
      (tester) async {
        final sections = List<DocumentSectionEntry>.generate(
          200,
          (i) => DocumentSectionEntry(
            sectionTitle: i % 25 == 0 ? 'Bloque clínico ${(i ~/ 25) + 1}' : null,
            label: 'Campo ${i + 1}',
            body: 'Hallazgo sintético número ${i + 1}: hemodinámicamente estable, '
                'afebril, tolerando vía oral sin complicaciones.',
            style: switch (i % 3) {
              0 => SectionStyle.narrative,
              1 => SectionStyle.table,
              _ => SectionStyle.bullets,
            },
          ),
        );

        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.build(
              palette: MedNexoPalette.clinicalTeal,
              brightness: Brightness.light,
            ),
            home: NotepadDocumentPreviewScreen(
              title: 'Nota extensa de prueba',
              templateTitle: 'SOAP',
              patientName: 'Paciente Sintético',
              sections: sections,
              onSaveNote: (_) async {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Scroll fluido en 20 pasos midiendo tiempo de frame en test harness (JIT debug).
        final scrollable = find.byType(ListView);
        await tester.drag(scrollable, const Offset(0, -100));
        await tester.pump();
        final frameUs = <int>[];
        for (var step = 0; step < 20; step++) {
          final sw = Stopwatch()..start();
          await tester.drag(scrollable, const Offset(0, -350));
          await tester.pump();
          sw.stop();
          frameUs.add(sw.elapsedMicroseconds);
        }
        final p95ScrollMs = _percentileMs(frameUs, 0.95);
        // ignore: avoid_print
        print('[perf-219] documento 200 secciones scroll p95=${p95ScrollMs.toStringAsFixed(2)} ms');
        expect(p95ScrollMs, lessThan(120.0));

        // Rotación vertical -> horizontal -> vertical sin overflow fatal ni excepción.
        tester.view.physicalSize = const Size(915, 412);
        await tester.pumpAndSettle();
        tester.view.physicalSize = const Size(412, 915);
        await tester.pumpAndSettle();

        // Ciclo de vida: segundo plano -> primer plano (transiciones válidas de Flutter).
        for (final state in const [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
          await tester.pump();
        }
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Vista de documento'), findsOneWidget);
      },
    );

    test('PWA no anuncia modelos locales ni DLC (presupuesto RAM web acotado)', () {
      const web = PlatformCapabilities.web;
      expect(web.localAi, isFalse);
      expect(web.dlc, isFalse);
      expect(web.localDb, isFalse);
    });
  });
}
