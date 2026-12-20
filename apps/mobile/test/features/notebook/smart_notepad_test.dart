import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/ai/ai_settings.dart';
import 'package:mednexo/ai/field_mapping.dart';
import 'package:mednexo/ai/rag/offline_rag_engine.dart';
import 'package:mednexo/app/state/app_scope.dart';
import 'package:mednexo/app/state/navigation_state.dart';
import 'package:mednexo/app/state/session.dart';
import 'package:mednexo/features/capture/page_train/page_train_models.dart';
import 'package:mednexo/features/notebook/smart_notepad_controller.dart';
import 'package:mednexo/features/notebook/smart_notepad_screen.dart';
import 'package:mednexo/platform/secure/keystore_secure_store.dart';
import 'package:mednexo/storage/local_storage_controller.dart';
import 'package:mednexo/templates/models/field_definition.dart';
import 'package:mednexo/templates/models/field_type.dart';
import 'package:mednexo/templates/models/template_models.dart';
import 'package:mednexo/templates/registry/asset_template_source.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _DiskTemplateSource implements OfficialTemplateSource {
  @override
  Future<List<Template>> loadSeedTemplates() async {
    final raw = File('assets/templates/soap.json').readAsStringSync();
    return [Template.fromJsonString(raw)];
  }
}

TemplateVersion _testTemplate() {
  final now = DateTime.now().toUtc();
  return TemplateVersion(
    id: 'tv-soap-1',
    templateId: 'soap',
    version: 1,
    contractVersion: 1,
    title: 'Nota SOAP',
    fields: const [
      FieldDefinition(
        key: 'motivo_consulta',
        label: 'Motivo de consulta',
        type: FieldType.multiline,
        order: 0,
      ),
      FieldDefinition(
        key: 'impresion_diagnostica',
        label: 'Impresión diagnóstica',
        type: FieldType.multiline,
        order: 1,
      ),
      FieldDefinition(
        key: 'indicaciones',
        label: 'Plan y tratamiento',
        type: FieldType.multiline,
        order: 2,
      ),
    ],
    createdAt: now,
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('SmartNotepadController', () {
    test('oculta/muestra subrayados, crea resaltador y reemplaza CIE-10 inline',
        () async {
      final controller = SmartNotepadController(
        template: _testTemplate(),
        initialText: 'Motivo de consulta: Fiebre y tos\nDiagnóstico: Pulmonía',
      );
      addTearDown(controller.dispose);

      await controller.runAutoMap(backend: const HeuristicFieldMapBackend());
      expect(controller.spans.length, greaterThanOrEqualTo(2));
      expect(controller.showHighlights, isTrue);

      controller.toggleHighlights();
      expect(controller.showHighlights, isFalse);
      controller.toggleHighlights();
      expect(controller.showHighlights, isTrue);

      // Crear resaltador personalizado seleccionando un texto.
      final idx = controller.text.indexOf('Pulmonía');
      controller.selection = TextSelection(
        baseOffset: idx,
        extentOffset: idx + 'Pulmonía'.length,
      );
      final custom = await controller.addCustomHighlighter(
        label: 'Signos de alarma',
        color: SmartNotepadController.palette.last,
        anchors: const ['Acudir si disnea'],
      );
      expect(controller.highlighterFor(custom.fieldKey)?.label, 'Signos de alarma');
      expect(controller.spans.any((s) => s.fieldKey == custom.fieldKey), isTrue);

      // Reemplazo CIE-10 inline.
      final cieSpan = Cie10UnderlineSpan(
        start: idx,
        end: idx + 'Pulmonía'.length,
        rawTerm: 'Pulmonía',
        suggestions: const [
          Cie10Suggestion(
            code: 'J18.9',
            description: 'Neumonía, no especificada',
            score: 0.92,
          ),
        ],
      );
      controller.replaceCie10Span(cieSpan, cieSpan.suggestions.first);
      expect(controller.text, contains('Neumonía, no especificada (J18.9)'));

      final docSections = controller.buildOrderedDocumentSections();
      expect(docSections, isNotEmpty);
    });
  });

  group('SmartNotepadScreen widget', () {
    testWidgets('carga texto desde burbuja de fotos, resalta y pasa a hoja',
        (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('mednexo_notepad_ui_');
      final storage = LocalStorageController(
        directoryProvider: () async => tempDir,
        secureStore: InMemorySecureKeyValueStore(),
        officialTemplateSource: _DiskTemplateSource(),
      );
      await tester.runAsync(() => storage.initialize());
      addTearDown(() async {
        await tester.runAsync(() => storage.close());
        storage.dispose();
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final session = Session(
        restoring: false,
        secureStore: InMemorySecureKeyValueStore(),
      );
      final aiSettings = AiSettings();
      final nav = NavigationState();
      addTearDown(() {
        session.dispose();
        aiSettings.dispose();
        nav.dispose();
      });

      await tester.pumpWidget(
        AppScope(
          session: session,
          aiSettings: aiSettings,
          navigation: nav,
          storage: storage,
          child: MaterialApp(
            home: SmartNotepadScreen(
              onCapturePhotos: (_) async => PageTrainResult(
                pages: const [
                  PageOcrPageResult(
                    page: 0,
                    name: 'p0.jpg',
                    text: 'Motivo de consulta: Dolor torácico opresivo\n'
                        'Indicaciones: Electrocardiograma urgente',
                    fragments: [],
                    latencyMs: 120,
                    avgConfidence: 0.95,
                  ),
                ],
                elapsedMs: 120,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pumpAndSettle();

      // Tocar el botón unificado de Importar -> Desde fotos (OCR) para pegar y auto-subrayar.
      await tester.tap(find.byKey(const ValueKey('smart_notepad_import_fab')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('smart_notepad_import_photos_option')),
      );
      await tester.pumpAndSettle();

      final textField = tester.widget<TextField>(
        find.byKey(const ValueKey('smart_notepad_editor')),
      );
      expect(textField.controller!.text, contains('Dolor torácico opresivo'));

      // Alternar visibilidad de subrayados.
      await tester
          .tap(find.byKey(const ValueKey('smart_notepad_toggle_highlights')));
      await tester.pump();
      expect(find.byIcon(Icons.visibility_off_outlined), findsOneWidget);

      // Continuar a la vista hoja Word/PDF.
      await tester
          .tap(find.byKey(const ValueKey('smart_notepad_continue_button')));
      await tester.pumpAndSettle();
      expect(find.text('Vista de documento'), findsOneWidget);
      expect(find.byKey(const ValueKey('doc_preview_export_pdf_button')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('doc_preview_finalize_button')),
          findsOneWidget);
    });

    test(
        'mapeo de Nota de Ingreso no duplica párrafos ni pierde secciones clínicas',
        () async {
      final raw = File('assets/templates/ingreso.json').readAsStringSync();
      final ingresoTpl = Template.fromJsonString(raw);
      final controller = SmartNotepadController(
        template: ingresoTpl.activeVersion!,
        initialText: '''
RESUMEN DE INGRESO
APELLIDOS: Pérez Gómez
NOMBRES: Paciente Sintético
EDAD: 68 AÑOS
LUGAR DE NACIMIENTO: Ciudad Demo
DIRECCIÓN: Sector Centro
FECHA DE INGRESO: 01/01/2026
SE TRATA DE PACIENTE MASCULINO DE 68 AÑOS DE EDAD CON ANTECEDENTES PATOLÓGICOS CONOCIDOS DE HIPERTENSIÓN ARTERIAL SISTÉMICA, QUIEN ES TRAÍDO POR FAMILIAR POR PRESENTAR DISNEA Y FIEBRE DE 48 HORAS DE EVOLUCIÓN.
ANTECEDENTES PERSONALES:
CARDIOVASCULARES: Hipertensión arterial en tratamiento regular.
INFECTOCONTAGIOSO: Niega.
QUIRÚRGICOS: Apendicectomía hace 20 años.
ALERGIA A MEDICAMENTOS: Niega.
HÁBITOS PSICOBIOLÓGICOS:
TABÁQUICOS: Niega.
ETÍLICOS: Ocasional.
ANTECEDENTES FAMILIARES:
MADRE: Viva, hipertensa.
PADRE: Fallecido por cardiopatía isquémica.
EXAMEN FUNCIONAL:
CARDIOVASCULAR: Disnea de moderados esfuerzos.
RESPIRATORIO: Tos seca persistente.
EXAMEN FÍSICO:
TA: 145/90 mmHg, FC: 96 lpm, FR: 22 rpm, Temp: 38.2 °C.
TORAX: Simétrico, crepitantes bibasales a la auscultación.
IMPRESIÓN DIAGNÓSTICA:
1. Neumonía adquirida en la comunidad.
2. Hipertensión arterial estadio II.
PARACLÍNICOS:
Hb 13.1 g/dl, Leucocitos 14.500/mm3, PCR elevada.
PLAN DE TRABAJO:
1. Hospitalización en sala general.
2. Antibioticoterapia empírica endovenosa.
''',
      );
      addTearDown(controller.dispose);

      await controller.runAutoMap(backend: const HeuristicFieldMapBackend());
      final sections = controller.buildOrderedDocumentSections();

      String? bodyOf(String labelPrefix) {
        for (final s in sections) {
          if (s.label.toLowerCase().startsWith(labelPrefix.toLowerCase())) {
            return s.body;
          }
        }
        return null;
      }

      // Verificar que el párrafo narrativo no se duplique en múltiples campos.
      final seTrataMatches = sections
          .where((s) => s.body.contains('SE TRATA DE PACIENTE'))
          .toList();
      expect(seTrataMatches, hasLength(1));
      expect(seTrataMatches.single.label, contains('Enfermedad actual'));

      expect(bodyOf('Datos del paciente'), contains('EDAD: 68 AÑOS'));
      expect(bodyOf('Datos del paciente'), isNot(contains('RESUMEN DE INGRESO')));
      expect(bodyOf('Antecedentes personales'), contains('CARDIOVASCULARES:'));
      expect(bodyOf('Antecedentes personales'), contains('TABÁQUICOS:'));
      expect(bodyOf('Antecedentes personales'),
          isNot(contains('ANTECEDENTES PERSONALES:')));
      expect(bodyOf('Antecedentes familiares'), contains('MADRE:'));
      expect(bodyOf('Antecedentes familiares'), contains('PADRE:'));
      expect(bodyOf('Examen funcional'), contains('RESPIRATORIO:'));
      expect(bodyOf('Examen funcional'), isNot(contains('EXAMEN FUNCIONAL:')));
      expect(bodyOf('Examen físico'), contains('TA: 145/90 mmHg'));
      expect(bodyOf('Examen físico'), isNot(contains('EXAMEN FÍSICO:')));
      expect(bodyOf('Diagnósticos presuntivos'), contains('Neumonía adquirida'));
      expect(bodyOf('Paraclínicos'), contains('Leucocitos 14.500'));
      expect(bodyOf('Plan de trabajo'), contains('Antibioticoterapia'));
      expect(bodyOf('Plan de trabajo'), isNot(contains('PLAN DE TRABAJO:')));
      expect(bodyOf('Observaciones adicionales'), isNull);

      // Cambiar de plantilla dentro de la libreta debe re-mapear los campos.
      await controller.switchTemplate(
        _testTemplate(),
        backend: const HeuristicFieldMapBackend(),
      );
      expect(controller.template.title, 'Nota SOAP');
      expect(controller.highlighters.map((h) => h.fieldKey),
          contains('impresion_diagnostica'));
    });
  });
}
