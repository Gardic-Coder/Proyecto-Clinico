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
import 'package:mednexo/storage/repositories/drift_note_repository.dart';
import 'package:mednexo/platform/secure/keystore_secure_store.dart';
import 'package:mednexo/templates/models/field_type.dart';
import 'package:mednexo/templates/models/note_models.dart';
import 'package:mednexo/templates/models/template_models.dart';
import 'package:mednexo/templates/registry/asset_template_source.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _DiskSeedTemplateSource implements OfficialTemplateSource {
  @override
  Future<List<Template>> loadSeedTemplates() async {
    final raw = File('assets/templates/soap.json').readAsStringSync();
    return [Template.fromJsonString(raw)];
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('DriftNoteRepository — ordenación y restauración', () {
    test('ordena por título, actualización y creación, y restoreNote reindexa FTS5',
        () async {
      final tempDir = Directory.systemTemp.createTempSync('mednexo_notes_repo_');
      final storage = LocalStorageController(
        directoryProvider: () async => tempDir,
        secureStore: InMemorySecureKeyValueStore(),
        officialTemplateSource: _DiskSeedTemplateSource(),
      );
      addTearDown(() async {
        await storage.close();
        storage.dispose();
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      await storage.initialize();
      expect(storage.isReady, isTrue);

      final repo = storage.noteRepository!;
      final soap = storage.templateRegistry!.all().first;
      final soapVersion = soap.activeVersion!.version;
      final t1 = DateTime.utc(2026, 12, 1, 10, 0);
      final t2 = DateTime.utc(2026, 12, 2, 10, 0);

      await repo.saveNote(
        Note(
          id: 'note-b',
          templateId: soap.id,
          templateVersion: soapVersion,
          title: 'Bronquitis aguda',
          status: NoteStatus.draft,
          values: const [
            NoteFieldValue(
              fieldKey: 'subjetivo',
              fieldType: FieldType.multiline,
              value: 'Tos persistente hace cinco días',
            ),
          ],
          createdAt: t1,
          updatedAt: t1,
        ),
      );

      await repo.saveNote(
        Note(
          id: 'note-a',
          templateId: soap.id,
          templateVersion: soapVersion,
          title: 'Asma controlada',
          status: NoteStatus.finalized,
          values: const [
            NoteFieldValue(
              fieldKey: 'subjetivo',
              fieldType: FieldType.multiline,
              value: 'Sin disnea nocturna',
            ),
          ],
          createdAt: t2,
          updatedAt: t2,
        ),
      );

      final byUpdatedDesc = await repo.listNotes(
        sortOrder: NoteSortOrder.updatedDesc,
      );
      expect(byUpdatedDesc.map((n) => n.id), ['note-a', 'note-b']);

      final byUpdatedAsc = await repo.listNotes(
        sortOrder: NoteSortOrder.updatedAsc,
      );
      expect(byUpdatedAsc.map((n) => n.id), ['note-b', 'note-a']);

      final byTitle = await repo.listNotes(
        sortOrder: NoteSortOrder.titleAsc,
      );
      expect(byTitle.map((n) => n.id), ['note-a', 'note-b']);

      expect(await repo.softDeleteNote('note-b'), isTrue);
      expect(await repo.searchNotes('persistente'), isEmpty);

      expect(await repo.restoreNote('note-b'), isTrue);
      final restoredSearch = await repo.searchNotes('persistente');
      expect(restoredSearch.map((n) => n.id), ['note-b']);
    });
  });

  group('Flujo UI completo — Crear, buscar, abrir detalle, editar y borrar nota',
      () {
    testWidgets('CRUD end-to-end de notas clínicas locales cifradas',
        (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('mednexo_notes_ui_');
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
      final navigation = NavigationState();
      final themeController = ThemeController(
        store: InMemoryThemePreferencesStore(),
      );
      final privacySettings = PrivacySettings(
        store: InMemoryPrivacyPreferencesStore(),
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
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Notas clínicas locales'), findsOneWidget);
      // En estado vacío no debe duplicarse el FAB junto al CTA central (#104).
      expect(find.byKey(const ValueKey('new_note_fab')), findsNothing);
      expect(find.byKey(const ValueKey('notes_sort_button')), findsOneWidget);

      // 1. Crear nota desde el CTA central -> abre selector de plantilla (#104).
      await tester.tap(find.text('Nueva nota'));
      await tester.pumpAndSettle();

      expect(find.text('Elige una plantilla'), findsOneWidget);
      // Marcar plantilla como predeterminada y seleccionarla.
      await tester.tap(find.byTooltip('Marcar como predeterminada'));
      await tester.pumpAndSettle();
      expect(find.text('Predeterminada'), findsOneWidget);

      await tester.tap(find.text('Nota SOAP'));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('smart_notepad_editor')), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('smart_notepad_title_field')),
        'Control cefalea tensional',
      );

      await tester.enterText(
        find.byKey(const ValueKey('smart_notepad_editor')),
        'Motivo: Cefalea occipital leve sin fiebre',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('smart_notepad_continue_button')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('doc_preview_finalize_button')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Control cefalea tensional'), findsOneWidget);
      // Con al menos una nota existente, el FAB sí debe mostrarse.
      expect(find.byKey(const ValueKey('new_note_fab')), findsOneWidget);

      // 2. Búsqueda FTS5 (sin coincidencias -> limpiar -> coincidencia real).
      await tester.enterText(
        find.byKey(const ValueKey('notes_search_field')),
        'neumonia',
      );
      await tester.pump(const Duration(milliseconds: 220));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Sin coincidencias'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('notes_search_field')),
        'occipital',
      );
      await tester.pump(const Duration(milliseconds: 220));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Control cefalea tensional'), findsOneWidget);

      // 3. Abrir nota existente -> abre primero el bloc de notas en blanco.
      await tester.tap(find.text('Control cefalea tensional'));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('smart_notepad_editor')), findsOneWidget);
      expect(find.text('Control cefalea tensional'), findsOneWidget);
      expect(find.textContaining('Cefalea occipital leve sin fiebre'), findsWidgets);

      // 4. Eliminar nota con confirmación y luego pulsar Deshacer.
      await tester.tap(find.byKey(const ValueKey('smart_notepad_delete_button')));
      await tester.pumpAndSettle();
      expect(find.text('¿Eliminar nota clínica?'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Eliminar'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Control cefalea tensional'), findsNothing);
      expect(find.text('Deshacer'), findsOneWidget);

      await tester.tap(find.text('Deshacer'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Control cefalea tensional'), findsOneWidget);
    });
  });
}
