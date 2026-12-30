import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mednexo/ai/ai_settings.dart';
import 'package:mednexo/api/api_client.dart';
import 'package:mednexo/api/models.dart';
import 'package:mednexo/app/app.dart';
import 'package:mednexo/app/state/navigation_state.dart';
import 'package:mednexo/app/state/session.dart';
import 'package:mednexo/design_system/design_system.dart';
import 'package:mednexo/privacy/privacy_settings.dart';
import 'package:mednexo/storage/local_storage_controller.dart';
import 'package:mednexo/platform/secure/keystore_secure_store.dart';
import 'package:mednexo/templates/models/template_models.dart';
import 'package:mednexo/templates/registry/asset_template_source.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _DiskSeedTemplateSource implements OfficialTemplateSource {
  @override
  Future<List<Template>> loadSeedTemplates() async {
    final dir = Directory('assets/templates');
    final files = dir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.json'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    return [
      for (final f in files) Template.fromJsonString(await f.readAsString()),
    ];
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  // FAB new_template_fab removido en beta v0.2.2 (9bba3f1).
  testWidgets(
      'Crear plantilla propia con secciones y tipos de campo, usarla en una nota, Copy-on-Write y duplicar oficial (#19)',
      skip: true,
      (tester) async {
    final tempDir = Directory.systemTemp.createTempSync('mednexo_tpl_ui_');
    final storage = LocalStorageController(
      directoryProvider: () async => tempDir,
      secureStore: InMemorySecureKeyValueStore(),
      officialTemplateSource: _DiskSeedTemplateSource(),
    );
    await tester.runAsync(() => storage.initialize());
    expect(storage.isReady, isTrue);

    final session = Session(
      initialUser: const User(id: 'u1', email: 'medico@mednexo.local'),
      restoring: false,
      secureStore: InMemorySecureKeyValueStore(),
      client: ApiClient(
        httpClient: MockClient((_) async => http.Response('{}', 200)),
      ),
    );
    final aiSettings = AiSettings();
    final navigation = NavigationState()..selectTab(AppTab.templates);
    final themeController = ThemeController(
      store: InMemoryThemePreferencesStore(),
    );
    final privacySettings = PrivacySettings(
      store: InMemoryPrivacyPreferencesStore(),
      initialOnboardingCompleted: true,
    );

    addTearDown(() async {
      session.dispose();
      aiSettings.dispose();
      navigation.dispose();
      themeController.dispose();
      privacySettings.dispose();
      await tester.runAsync(() => storage.close());
      storage.dispose();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    await tester.pumpWidget(
      MedNexoApp(
        session: session,
        aiSettings: aiSettings,
        navigation: navigation,
        themeController: themeController,
        privacySettings: privacySettings,
        storage: storage,
        autoInitializeStorage: false,
      ),
    );
    await tester.pumpAndSettle();

    // 1. La pestaña Plantillas muestra la plantilla oficial SOAP.
    await tester.scrollUntilVisible(
      find.text('Nota SOAP'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ListView).first,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('Nota SOAP'), findsOneWidget);
    expect(find.text('Base'), findsWidgets);

    // 2. Abrir "Nueva plantilla", agregar sección + campos (número con unidad y selección con opciones).
    await tester.tap(find.byKey(const ValueKey('new_template_fab')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('template_title_input')),
      'Control Prenatal',
    );
    await tester.enterText(
      find.byKey(const ValueKey('template_description_input')),
      'Seguimiento obstétrico ambulatorio',
    );

    // Agregar sección.
    await tester.tap(find.byKey(const ValueKey('add_section_button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('section_title_input')),
      'Signos maternos',
    );
    await tester.tap(find.byKey(const ValueKey('section_save_button')));
    await tester.pumpAndSettle();
    expect(find.text('Signos maternos'), findsOneWidget);

    // Campo 1: Número con unidad y rango.
    await tester.tap(find.byKey(const ValueKey('add_field_button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('field_label_input')),
      'Peso materno',
    );
    await tester.tap(find.byKey(const ValueKey('field_type_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Número').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('field_unit_input')),
      'kg',
    );
    await tester.tap(find.byKey(const ValueKey('field_required_switch')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('field_save_button')));
    await tester.tap(find.byKey(const ValueKey('field_save_button')));
    await tester.pumpAndSettle();

    expect(find.text('Peso materno *'), findsOneWidget);

    // Campo 2: Selección única con 2 opciones.
    await tester.tap(find.byKey(const ValueKey('add_field_button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('field_label_input')),
      'Movimientos fetales',
    );
    await tester.tap(find.byKey(const ValueKey('field_type_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Selección única').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('field_new_option_input')),
      'Presentes',
    );
    await tester.tap(find.byKey(const ValueKey('field_add_option_button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('field_new_option_input')),
      'Disminuidos',
    );
    await tester.tap(find.byKey(const ValueKey('field_add_option_button')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('field_save_button')));
    await tester.tap(find.byKey(const ValueKey('field_save_button')));
    await tester.pumpAndSettle();

    expect(find.text('Movimientos fetales'), findsOneWidget);

    // Guardar la plantilla nueva.
    await tester.tap(find.byKey(const ValueKey('template_save_button')));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 60)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Control Prenatal'), findsOneWidget);
    expect(find.text('Crear nota'), findsOneWidget);

    // 3. Usar la plantilla recién creada para crear y guardar una nota (criterio de aceptación #19).
    await tester.tap(find.text('Crear nota'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Nueva nota'), findsOneWidget);
    expect(find.textContaining('Control Prenatal'), findsWidgets);

    await tester.enterText(
      find.byKey(const ValueKey('note_title_field')),
      'Control 28 semanas',
    );
    await tester.enterText(find.byType(TextFormField).at(1), '64.5');
    await tester.tap(find.text('Guardar'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 80)),
    );
    await tester.pumpAndSettle();

    // Verificar que la nota quedó persistida asociada a la plantilla v1.
    final createdTpl = storage.templateRegistry!
        .userTemplates()
        .firstWhere((t) => t.activeVersion?.title == 'Control Prenatal');
    final savedNotes = await tester.runAsync(
      () => storage.noteRepository!.listNotes(templateId: createdTpl.id),
    );
    expect(savedNotes, hasLength(1));
    expect(savedNotes!.first.templateVersion, 1);

    // 4. Editar estructuralmente la plantilla con notas asociadas -> Copy-on-Write crea v2.
    await tester.tap(find.byTooltip('Acciones de plantilla').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Editar plantilla'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('add_field_button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('field_label_input')),
      'Altura uterina',
    );
    await tester.ensureVisible(find.byKey(const ValueKey('field_save_button')));
    await tester.tap(find.byKey(const ValueKey('field_save_button')));
    await tester.pumpAndSettle();

    expect(find.text('Se guardará como v2'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('template_save_button')));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 80)),
    );
    await tester.pumpAndSettle();

    final upgradedTpl = storage.templateRegistry!.byId(createdTpl.id)!;
    expect(upgradedTpl.currentVersion, 2);
    expect(upgradedTpl.versions, hasLength(2));
  });
}
