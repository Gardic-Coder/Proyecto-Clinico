import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:mednexo/ai/ai_settings.dart';
import 'package:mednexo/app/state/app_scope.dart';
import 'package:mednexo/app/state/navigation_state.dart';
import 'package:mednexo/app/state/session.dart';
import 'package:mednexo/features/notebook/smart_notepad_screen.dart';
import 'package:mednexo/platform/secure/keystore_secure_store.dart';
import 'package:mednexo/storage/local_storage_controller.dart';
import 'package:mednexo/templates/registry/asset_template_source.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'SmartNotepadScreen E2E en dispositivo: cambio de plantilla, mapeo y vista PDF sin overflow',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final tempDir =
          await Directory.systemTemp.createTemp('mednexo_e2e_notepad_');
      final storage = LocalStorageController(
        secureStore: InMemorySecureKeyValueStore(),
        directoryProvider: () async => tempDir,
        officialTemplateSource: AssetTemplateSource(),
      );
      await storage.initialize();

      final allTemplates = storage.templateRegistry!.all();
      expect(allTemplates.length, greaterThanOrEqualTo(2));
      final evolucion = allTemplates.firstWhere(
        (t) =>
            (t.slug ?? '').toLowerCase() == 'evolucion' ||
            (t.activeVersion?.title ?? '').toLowerCase().contains('evoluci'),
        orElse: () => allTemplates.first,
      );
      final ingreso = allTemplates.firstWhere(
        (t) =>
            (t.slug ?? '').toLowerCase() == 'ingreso' ||
            (t.activeVersion?.title ?? '').toLowerCase().contains('ingreso'),
      );

      final capturedErrors = <FlutterErrorDetails>[];
      final oldOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        capturedErrors.add(details);
        oldOnError?.call(details);
      };

      final session = Session(
        restoring: false,
        secureStore: InMemorySecureKeyValueStore(),
      );
      final nav = NavigationState();
      final aiSettings = AiSettings();

      try {
        await tester.pumpWidget(
          AppScope(
            session: session,
            aiSettings: aiSettings,
            navigation: nav,
            storage: storage,
            child: MaterialApp(
              home: SmartNotepadScreen(
                templateId: evolucion.id,
                initialTitle: 'Prueba E2E',
                initialText: '''
RESUMEN DE INGRESO
APELLIDOS: Demo Prueba
NOMBRES: Paciente Sintético
EDAD: 55 AÑOS
SE TRATA DE PACIENTE MASCULINO DE 55 AÑOS DE EDAD CON ANTECEDENTE DE HIPERTENSIÓN ARTERIAL QUIEN ACUDE POR DISNEA DE 24 HORAS.
ANTECEDENTES PERSONALES:
CARDIOVASCULARES: Hipertensión arterial en control.
HÁBITOS PSICOBIOLÓGICOS:
TABÁQUICOS: Niega.
ANTECEDENTES FAMILIARES:
MADRE: Viva, hipertensa.
EXAMEN FUNCIONAL:
RESPIRATORIO: Disnea de esfuerzo.
EXAMEN FÍSICO:
TA: 130/80 mmHg, FC: 82 lpm.
IMPRESIÓN DIAGNÓSTICA:
1. Síndrome bronquial agudo.
PARACLÍNICOS:
Leucocitos 9.200/mm3.
PLAN DE TRABAJO:
1. Control ambulatorio y espirometría.
''',
              ),
            ),
          ),
        );

        await tester.pumpAndSettle(const Duration(milliseconds: 500));

        // 1. Cambiar de Nota de Evolución a Nota de Ingreso usando el selector de la libreta.
        final tplChip = find.byKey(const ValueKey('smart_notepad_template_chip'));
        expect(tplChip, findsOneWidget);
        await tester.tap(tplChip);
        await tester.pumpAndSettle();

        final ingresoTitle = ingreso.activeVersion!.title;
        await tester.tap(find.text(ingresoTitle).last);
        await tester.pumpAndSettle(const Duration(milliseconds: 500));

        // 2. Ir a la vista tipo Word/PDF y comprobar que no hay overflow ni títulos repetidos.
        await tester
            .tap(find.byKey(const ValueKey('smart_notepad_continue_button')));
        await tester.pumpAndSettle();

        expect(find.text('Vista de documento'), findsOneWidget);
        expect(find.byKey(const ValueKey('doc_preview_export_pdf_button')),
            findsOneWidget);
        expect(find.byKey(const ValueKey('doc_preview_save_draft_button')),
            findsOneWidget);
        expect(find.byKey(const ValueKey('doc_preview_finalize_button')),
            findsOneWidget);

        // Verificar que no hubo errores de layout/overflow (ni línea amarilla/negra).
        final overflowErrors = capturedErrors
            .where((e) => e.exceptionAsString().contains('overflowed'))
            .toList();
        expect(overflowErrors, isEmpty,
            reason: 'No debe existir RenderFlex overflow en pantalla real.');

        // Verificar contenido mapeado sin repetir encabezados vacíos.
        expect(find.textContaining('EDAD: 55 AÑOS'), findsOneWidget);
        expect(find.textContaining('SE TRATA DE PACIENTE'), findsOneWidget);
        expect(find.text('ANTECEDENTES PERSONALES:'), findsNothing);
        expect(find.text('EXAMEN FUNCIONAL:'), findsNothing);
        expect(find.text('EXAMEN FÍSICO:'), findsNothing);
      } finally {
        FlutterError.onError = oldOnError;
        session.dispose();
        aiSettings.dispose();
        nav.dispose();
        await storage.close();
        storage.dispose();
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      }
    },
  );
}
