import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/ai/ai_settings.dart';
import 'package:mednexo/app/router/app_router.dart';
import 'package:mednexo/app/state/app_scope.dart';
import 'package:mednexo/app/state/navigation_state.dart';
import 'package:mednexo/app/state/session.dart';
import 'package:mednexo/calculators/registry/asset_calculator_source.dart';
import 'package:mednexo/design_system/design_system.dart';
import 'package:mednexo/features/notebook/notebook_screen.dart';
import 'package:mednexo/platform/secure/keystore_secure_store.dart';
import 'package:mednexo/storage/local_storage_controller.dart';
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

Widget _wrap({
  required LocalStorageController storage,
  required Session session,
  required AiSettings aiSettings,
  required NavigationState navigation,
  required Widget home,
}) {
  const router = AppRouter(enableAiCapture: false);
  return AppScope(
    session: session,
    aiSettings: aiSettings,
    navigation: navigation,
    storage: storage,
    child: MaterialApp(
      theme: AppTheme.build(
        palette: MedNexoPalette.clinicalTeal,
        brightness: Brightness.light,
      ),
      onGenerateRoute: router.onGenerateRoute,
      home: home,
    ),
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('la libreta carga, analiza texto y guarda la nota con fragmentos',
      (tester) async {
    final tempDir = Directory.systemTemp.createTempSync('mednexo_notebook_');
    final storage = LocalStorageController(
      directoryProvider: () async => tempDir,
      secureStore: InMemorySecureKeyValueStore(),
      officialTemplateSource: _DiskTemplateSource(),
      officialCalculatorSource: const InMemoryOfficialCalculatorSource([]),
    );
    final session = Session(
      restoring: false,
      secureStore: InMemorySecureKeyValueStore(),
    );
    final aiSettings = AiSettings();
    final navigation = NavigationState();
    addTearDown(() async {
      await storage.close();
      storage.dispose();
      session.dispose();
      aiSettings.dispose();
      navigation.dispose();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    await tester.runAsync(() => storage.initialize());
    final soap = storage.templateRegistry!.all().single;

    await tester.pumpWidget(
      _wrap(
        storage: storage,
        session: session,
        aiSettings: aiSettings,
        navigation: navigation,
        home: NotebookScreen(
          templateId: soap.id,
          autosaveDebounce: const Duration(milliseconds: 10),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Libreta inteligente'), findsOneWidget);
    expect(find.text('Motivo de consulta'), findsWidgets);

    await tester.enterText(
      find.byKey(const ValueKey('notebook_paste_field')),
      'Motivo: cefalea de tres días\nTA 140/90\nPlan: control en una semana',
    );
    await tester.tap(find.byKey(const ValueKey('notebook_analyze_button')));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('cefalea'), findsWidgets);
    expect(find.textContaining('control en una semana'), findsWidgets);

    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    final draftNow = await storage.noteDraftStore!.loadDraft();
    expect(draftNow, isNotNull);
    expect(draftNow!.fragments, isNotEmpty);

    // Simula cerrar y reabrir la libreta: la copia cifrada se restaura.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      _wrap(
        storage: storage,
        session: session,
        aiSettings: aiSettings,
        navigation: navigation,
        home: NotebookScreen(
          templateId: soap.id,
          autosaveDebounce: const Duration(milliseconds: 10),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('Se restauró la libreta pendiente de guardar.'),
      findsOneWidget,
    );
    expect(find.textContaining('cefalea'), findsWidgets);

    final saveButton = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'Guardar'),
    );
    saveButton.onPressed!();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('No se pudo guardar'), findsNothing);

    final notes = await storage.noteRepository!.listNotes();
    expect(notes, hasLength(1));
    expect(await storage.noteDraftStore!.loadDraft(), isNull);
    final bundle =
        await storage.noteRepository!.getNoteWithFragments(notes.single.id);
    expect(bundle, isNotNull);
    expect(bundle!.fragments, isNotEmpty);
    expect(
      bundle.fragments.map((f) => f.text).join('\n'),
      contains('cefalea'),
    );
  });
}
