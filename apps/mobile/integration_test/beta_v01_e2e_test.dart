import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:mednexo/ai/ai_settings.dart';
import 'package:mednexo/api/models.dart';
import 'package:mednexo/app/app.dart';
import 'package:mednexo/app/state/navigation_state.dart';
import 'package:mednexo/app/state/session.dart';
import 'package:mednexo/features/updates/app_update_service.dart';
import 'package:mednexo/platform/secure/keystore_secure_store.dart';
import 'package:mednexo/storage/local_storage_controller.dart';
import 'package:mednexo/templates/registry/asset_template_source.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Beta v0.1 E2E en Android real: 3 tabs, libreta directa, importación unificada, plantillas y canal OTA nativo',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final tempDir =
          await Directory.systemTemp.createTemp('mednexo_e2e_beta_v01_');
      final storage = LocalStorageController(
        secureStore: InMemorySecureKeyValueStore(),
        directoryProvider: () async => tempDir,
        officialTemplateSource: AssetTemplateSource(),
      );
      await storage.initialize();

      final session = Session(
        initialUser: const User(id: 'beta-1', email: 'beta@mednexo.local'),
        restoring: false,
        secureStore: InMemorySecureKeyValueStore(),
      );
      final navigation = NavigationState();
      final aiSettings = AiSettings();

      try {
        // 1. Verificar canal nativo Android AppUpdaterChannel en dispositivo real.
        final updateService = AppUpdateService();
        expect(updateService.isSupported, isTrue);
        final installed = await updateService.getInstalledVersion();
        expect(installed, isNotNull);
        expect(installed!.versionName, '0.2.0');
        expect(installed.buildNumber, greaterThan(0));
        updateService.dispose();

        // 2. Arrancar MedNexoApp autenticada.
        await tester.pumpWidget(
          MedNexoApp(
            session: session,
            aiSettings: aiSettings,
            navigation: navigation,
            storage: storage,
          ),
        );
        await tester.pumpAndSettle();

        // 3. Verificar shell de 3 pestañas (Calculadoras oculta).
        expect(find.byType(NavigationDestination), findsNWidgets(3));
        expect(find.text('Calculadoras'), findsNothing);
        expect(find.text('Cifrado local'), findsOneWidget);

        // 4. Verificar que NO existan los 3 chips redundantes en Notas.
        expect(find.byKey(const ValueKey('capture_photos_to_note_button')), findsNothing);
        expect(find.byKey(const ValueKey('notebook_button')), findsNothing);
        expect(find.byKey(const ValueKey('import_document_button')), findsNothing);

        // 5. Tocar "Nueva nota" -> abre directamente la Libreta Inteligente.
        await tester.tap(find.text('Nueva nota'));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('smart_notepad_template_chip')), findsOneWidget);
        expect(find.byKey(const ValueKey('smart_notepad_editor')), findsOneWidget);
        expect(find.byKey(const ValueKey('smart_notepad_import_fab')), findsOneWidget);

        // 6. Verificar escritura manual libre en la libreta.
        await tester.enterText(
          find.byKey(const ValueKey('smart_notepad_editor')),
          'Paciente sintético refiere mejoría clínica sin fiebre.',
        );
        await tester.pump();
        final editor = tester.widget<TextField>(
          find.byKey(const ValueKey('smart_notepad_editor')),
        );
        expect(editor.controller!.text, contains('mejoría clínica'));

        // 7. Abrir botón unificado "Importar" -> muestra Desde fotos y Documento.
        await tester.tap(find.byKey(const ValueKey('smart_notepad_import_fab')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('smart_notepad_import_photos_option')), findsOneWidget);
        expect(find.byKey(const ValueKey('smart_notepad_import_doc_option')), findsOneWidget);

        // Cerrar sheet y volver a Notas.
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tester.pageBack();
        await tester.pumpAndSettle();

        // 8. Ir a Plantillas -> verificar sin "Nueva plantilla" ni JSON; duplicar -> editor solo clasificación con "Fijo".
        await tester.tap(
          find.descendant(
            of: find.byType(NavigationBar),
            matching: find.text('Plantillas'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('new_template_fab')), findsNothing);
        expect(find.byKey(const ValueKey('import_template_json')), findsNothing);
        expect(find.text('Duplicar y personalizar'), findsWidgets);

        await tester.tap(find.text('Duplicar y personalizar').first);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('tpl_highlighter___fixed__')), findsOneWidget);
        expect(find.byKey(const ValueKey('template_classifier_save_button')), findsOneWidget);

        await tester.pageBack();
        await tester.pumpAndSettle();

        // 9. Ir a Ajustes -> verificar selector Normal/Pro y Buscar actualizaciones.
        await tester.tap(
          find.descendant(
            of: find.byType(NavigationBar),
            matching: find.text('Ajustes'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('settings_ai_mode_segmented')), findsOneWidget);
        expect(find.text('Normal (Lite)'), findsOneWidget);
        expect(find.text('Pro (IA Local)'), findsOneWidget);

        await tester.ensureVisible(
          find.byKey(const ValueKey('settings_check_updates_tile')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('settings_check_updates_tile')),
          findsOneWidget,
        );
      } finally {
        storage.dispose();
        session.dispose();
        navigation.dispose();
        aiSettings.dispose();
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      }
    },
  );
}
