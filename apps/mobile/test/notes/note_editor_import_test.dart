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
import 'package:mednexo/features/notes/note_editor_screen.dart';
import 'package:mednexo/platform/secure/keystore_secure_store.dart';
import 'package:mednexo/storage/local_storage_controller.dart';
import 'package:mednexo/templates/models/note_models.dart';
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

  testWidgets('un documento importado se precarga y guarda como nota editable',
      (tester) async {
    final tempDir = Directory.systemTemp.createTempSync('mednexo_import_note_');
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
    const imported =
        'Historia clínica\nPaciente: María Fernanda Rojas Peña\nPlan: control.';

    await tester.pumpWidget(
      _wrap(
        storage: storage,
        session: session,
        aiSettings: aiSettings,
        navigation: navigation,
        home: NoteEditorScreen(
          templateId: soap.id,
          initialText: imported,
          initialTitle: 'Importado: sample.docx',
          initialTextSource: NoteValueSource.pdfImport,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final title = tester
        .widget<TextFormField>(find.byKey(const ValueKey('note_title_field')))
        .controller!
        .text;
    expect(title, 'Importado: sample.docx');

    final field = tester.widget<TextFormField>(
      find.byKey(const ValueKey('field_enfermedad_actual')),
    );
    expect(field.controller?.text, imported);

    await tester.tap(find.text('Guardar'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 120)),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('por revisar'), findsNothing);
    expect(find.textContaining('No se pudo guardar'), findsNothing);
    expect(find.byKey(const ValueKey('save_note_button')), findsNothing);

    final notes = await storage.noteRepository!.listNotes();
    expect(notes, hasLength(1));
    final saved = notes.single;
    expect(saved.title, 'Importado: sample.docx');
    expect(saved.valueByKey('enfermedad_actual')?.value, imported);
    expect(
      saved.valueByKey('enfermedad_actual')?.source,
      NoteValueSource.pdfImport,
    );
  });
}
