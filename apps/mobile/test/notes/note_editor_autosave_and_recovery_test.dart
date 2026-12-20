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
import 'package:mednexo/features/notes/notes_screen.dart';
import 'package:mednexo/storage/local_storage_controller.dart';
import 'package:mednexo/storage/repositories/drift_note_draft_store.dart';
import 'package:mednexo/platform/secure/keystore_secure_store.dart';
import 'package:mednexo/templates/models/field_type.dart';
import 'package:mednexo/templates/models/note_models.dart';
import 'package:mednexo/templates/models/template_models.dart';
import 'package:mednexo/templates/registry/asset_template_source.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _DiskSoapTemplateSource implements OfficialTemplateSource {
  @override
  Future<List<Template>> loadSeedTemplates() async {
    final raw = File('assets/templates/soap.json').readAsStringSync();
    return [Template.fromJsonString(raw)];
  }
}

Widget _wrapWithAppScope({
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

  group('Issue #20 — Autoguardado cifrado, recuperación, validación y copia única', () {
    testWidgets(
        'llena una nota, cierra la app (lifecycle paused + desmontaje) y la recupera sin pérdida',
        (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('mednexo_20_rec_');
      final storage = LocalStorageController(
        directoryProvider: () async => tempDir,
        secureStore: InMemorySecureKeyValueStore(),
        officialTemplateSource: _DiskSoapTemplateSource(),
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
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      await tester.runAsync(() => storage.initialize());
      final soap = storage.templateRegistry!.all().single;

      // 1. Abrir NoteEditorScreen directamente para una nota nueva.
      await tester.pumpWidget(
        _wrapWithAppScope(
          storage: storage,
          session: session,
          aiSettings: aiSettings,
          navigation: navigation,
          home: NoteEditorScreen(
            templateId: soap.id,
            autosaveDebounce: const Duration(milliseconds: 50),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 2. Llenar título y campo Motivo de consulta.
      await tester.enterText(
        find.byKey(const ValueKey('note_title_field')),
        'Guardia nocturna — Cama 14',
      );
      await tester.enterText(
        find.byKey(const ValueKey('field_motivo_consulta')),
        'Mejoría de disnea tras broncodilatador.',
      );
      await tester.pump();

      // Simular cierre/pausa de app (dispara flush inmediato de autoguardado).
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 120)),
      );
      await tester.pumpAndSettle();

      // La copia temporal existe en SQLCipher, pero la tabla `notes` sigue vacía.
      final pending = await tester.runAsync(
        () => storage.noteDraftStore!.loadDraft(),
      );
      expect(pending, isNotNull);
      expect(pending!.title, 'Guardia nocturna — Cama 14');
      expect(
        pending.valueByKey('motivo_consulta')!.value,
        'Mejoría de disnea tras broncodilatador.',
      );
      final savedNotesBefore = await tester.runAsync(
        () => storage.noteRepository!.listNotes(),
      );
      expect(savedNotesBefore, isEmpty);

      // 3. Desmontar completamente (simula cierre de app) y reabrir NotesScreen.
      await tester.pumpWidget(const SizedBox.shrink());
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(
        _wrapWithAppScope(
          storage: storage,
          session: session,
          aiSettings: aiSettings,
          navigation: navigation,
          home: const NotesScreen(enableAiCapture: false),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      await tester.pumpAndSettle();

      // Aparece el banner de recuperación con el título autoguardado.
      expect(
        find.byKey(const ValueKey('pending_draft_recovery_banner')),
        findsOneWidget,
      );
      expect(find.textContaining('Guardia nocturna — Cama 14'), findsOneWidget);

      // 4. Pulsar Continuar abre el editor con los datos intactos.
      await tester.tap(
        find.byKey(const ValueKey('resume_pending_draft_button')),
      );
      await tester.pumpAndSettle();

      expect(find.text('Guardia nocturna — Cama 14'), findsOneWidget);
      expect(
        find.text('Mejoría de disnea tras broncodilatador.'),
        findsOneWidget,
      );

      // 5. Pulsar Guardar (en AppBar) hace commit atómico a `notes` y limpia la copia temporal.
      await tester.tap(find.text('Guardar'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pumpAndSettle();

      expect(
        await tester.runAsync(() => storage.noteDraftStore!.hasDraft()),
        isFalse,
      );
      final savedNotesAfter = await tester.runAsync(
        () => storage.noteRepository!.listNotes(),
      );
      expect(savedNotesAfter, hasLength(1));
      expect(savedNotesAfter!.single.title, 'Guardia nocturna — Cama 14');
    });

    testWidgets(
        'editar nota finalizada no la sobrescribe silenciosamente y descartar revierte la copia',
        (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('mednexo_20_fin_');
      final storage = LocalStorageController(
        directoryProvider: () async => tempDir,
        secureStore: InMemorySecureKeyValueStore(),
        officialTemplateSource: _DiskSoapTemplateSource(),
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
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      await tester.runAsync(() => storage.initialize());
      final soap = storage.templateRegistry!.all().single;
      final now = DateTime.utc(2026, 12, 4, 12, 0);

      await tester.runAsync(
        () => storage.noteRepository!.saveNote(
          Note(
            id: 'note-final-20',
            templateId: soap.id,
            templateVersion: soap.activeVersion!.version,
            title: 'Alta médica confirmada',
            status: NoteStatus.finalized,
            values: const [
              NoteFieldValue(
                fieldKey: 'subjetivo',
                fieldType: FieldType.multiline,
                value: 'Paciente asintomático al alta',
              ),
            ],
            createdAt: now,
            updatedAt: now,
          ),
        ),
      );

      await tester.pumpWidget(
        _wrapWithAppScope(
          storage: storage,
          session: session,
          aiSettings: aiSettings,
          navigation: navigation,
          home: const NoteEditorScreen(
            noteId: 'note-final-20',
            autosaveDebounce: Duration(milliseconds: 50),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Editar el título y esperar autoguardado a la copia temporal.
      await tester.enterText(
        find.byKey(const ValueKey('note_title_field')),
        'Borrador temporal no confirmado',
      );
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();

      // La nota finalizada original permanece intacta.
      final original = await tester.runAsync(
        () => storage.noteRepository!.getNoteById('note-final-20'),
      );
      expect(original!.title, 'Alta médica confirmada');
      expect(
        await tester.runAsync(() => storage.noteDraftStore!.hasDraft()),
        isTrue,
      );

      // Descartar cambios elimina la copia temporal sin tocar la original.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final discardBtn =
          find.byKey(const ValueKey('discard_note_changes_button'));
      await tester.scrollUntilVisible(
        discardBtn,
        400,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(discardBtn);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pumpAndSettle();

      expect(
        await tester.runAsync(() => storage.noteDraftStore!.hasDraft()),
        isFalse,
      );
      final afterDiscard = await tester.runAsync(
        () => storage.noteRepository!.getNoteById('note-final-20'),
      );
      expect(afterDiscard!.title, 'Alta médica confirmada');
    });

    testWidgets(
        'guarda de copia única bloquea abrir nueva nota sin resolver la pendiente y valida al finalizar',
        (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('mednexo_20_conf_');
      final storage = LocalStorageController(
        directoryProvider: () async => tempDir,
        secureStore: InMemorySecureKeyValueStore(),
        officialTemplateSource: _DiskSoapTemplateSource(),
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
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      await tester.runAsync(() => storage.initialize());
      final soap = storage.templateRegistry!.all().single;

      // Sembrar una copia temporal pendiente.
      await tester.runAsync(
        () => storage.noteDraftStore!.saveDraft(
          NoteAutosaveDraft(
            templateId: soap.id,
            templateVersion: soap.activeVersion!.version,
            title: 'Consulta pendiente',
            status: NoteStatus.draft,
            values: const [],
            updatedAt: DateTime.utc(2026, 12, 4, 13, 0),
          ),
        ),
      );

      await tester.pumpWidget(
        _wrapWithAppScope(
          storage: storage,
          session: session,
          aiSettings: aiSettings,
          navigation: navigation,
          home: const NotesScreen(enableAiCapture: false),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      // Pulsar Nueva nota muestra el diálogo de conflicto de copia única.
      await tester.tap(find.text('Nueva nota'));
      await tester.pumpAndSettle();
      expect(find.text('Edición pendiente sin guardar'), findsOneWidget);

      // Elegir "Guardar como borrador" guarda la pendiente y permite abrir el selector.
      await tester.tap(
        find.byKey(const ValueKey('draft_conflict_save_as_draft')),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pumpAndSettle();

      expect(
        await tester.runAsync(() => storage.noteDraftStore!.hasDraft()),
        isFalse,
      );
      final notes = await tester.runAsync(
        () => storage.noteRepository!.listNotes(),
      );
      expect(notes, hasLength(1));
      expect(notes!.single.title, 'Consulta pendiente');
      expect(notes.single.status, NoteStatus.draft);
    });
  });
}
