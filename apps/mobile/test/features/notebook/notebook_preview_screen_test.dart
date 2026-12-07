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
import 'package:mednexo/features/notebook/notebook_preview_screen.dart';
import 'package:mednexo/features/notebook/notebook_screen.dart';
import 'package:mednexo/patients/models/patient.dart';
import 'package:mednexo/platform/secure/keystore_secure_store.dart';
import 'package:mednexo/storage/local_storage_controller.dart';
import 'package:mednexo/templates/models/field_type.dart';
import 'package:mednexo/templates/models/note_fragment.dart';
import 'package:mednexo/templates/models/note_models.dart';
import 'package:mednexo/templates/models/template_models.dart';
import 'package:mednexo/templates/registry/asset_template_source.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _DiskSoapSource implements OfficialTemplateSource {
  @override
  Future<List<Template>> loadSeedTemplates() async {
    final raw = File('assets/templates/soap.json').readAsStringSync();
    return [Template.fromJsonString(raw)];
  }
}

TemplateVersion _loadSoapVersion() {
  final raw = File('assets/templates/soap.json').readAsStringSync();
  return Template.fromJsonString(raw).activeVersion!;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('NotebookPreviewScreen (#217)', () {
    testWidgets('muestra diff de origen, valida obligatorios al finalizar y permite borrador', (tester) async {
      final soap = _loadSoapVersion();
      final now = DateTime.utc(2026, 12, 6);
      final note = Note(
        id: 'note-preview-1',
        patientId: kPlaceholderPatientId,
        templateId: soap.templateId,
        templateVersion: soap.version,
        contractVersion: kNoteContractVersion,
        title: 'Control hipertensión',
        status: NoteStatus.draft,
        values: const [
          NoteFieldValue(
            fieldKey: 'motivo_consulta',
            fieldType: FieldType.multiline,
            value: 'Cefalea matutina',
            source: NoteValueSource.ocr,
          ),
        ],
        createdAt: now,
        updatedAt: now,
      );
      final fragments = [
        NoteFragment(
          id: 'frag-1',
          noteId: note.id,
          text: 'Motivo: cefalea matutina desde ayer',
          source: NoteFragmentSource.ocr,
          fieldKey: 'motivo_consulta',
          orderIndex: 0,
          revision: 1,
          createdAt: now,
          updatedAt: now,
        ),
      ];

      NoteStatus? committedStatus;
      Map<String, Object?>? committedOverrides;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(
            palette: MedNexoPalette.clinicalTeal,
            brightness: Brightness.light,
          ),
          home: NotebookPreviewScreen(
            template: soap,
            initialTitle: note.title,
            initialNote: note,
            fragments: fragments,
            reviewFieldKeys: const {'motivo_consulta'},
            provenanceByFragmentId: const {'frag-1': 'Local · OCR'},
            onCommit: ({
              required String title,
              required NoteStatus status,
              required Map<String, Object?> fieldOverrides,
            }) async {
              committedStatus = status;
              committedOverrides = fieldOverrides;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // El panel de texto original (diff) está visible y se puede ocultar/mostrar.
      expect(find.byKey(const ValueKey('preview_source_motivo_consulta')), findsOneWidget);
      expect(find.textContaining('[Local · OCR] Motivo: cefalea matutina'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('preview_toggle_diff')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('preview_source_motivo_consulta')), findsNothing);

      // Editar inline marca el campo como Editado.
      await tester.enterText(
        find.byKey(const ValueKey('field_motivo_consulta')),
        'Cefalea matutina persistente',
      );
      await tester.pumpAndSettle();
      expect(find.text('Editado'), findsOneWidget);

      // Borrar el título e intentar finalizar dispara banner de validación.
      await tester.enterText(find.byKey(const ValueKey('preview_title_field')), '');
      await tester.tap(find.byKey(const ValueKey('preview_finalize_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('preview_validation_banner')), findsOneWidget);
      expect(committedStatus, isNull);

      // Restaurar título y guardar como borrador (permite obligatorios vacíos).
      await tester.enterText(
        find.byKey(const ValueKey('preview_title_field')),
        'Control hipertensión corregido',
      );
      await tester.tap(find.byKey(const ValueKey('preview_save_draft_button')));
      await tester.pumpAndSettle();

      expect(committedStatus, NoteStatus.draft);
      expect(
        committedOverrides?['motivo_consulta'],
        'Cefalea matutina persistente',
      );
    });

    testWidgets('volver desde Vista previa a Libreta conserva ediciones y permite guardar', (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('mednexo_preview_flow_');
      final storage = LocalStorageController(
        directoryProvider: () async => tempDir,
        secureStore: InMemorySecureKeyValueStore(),
        officialTemplateSource: _DiskSoapSource(),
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
        AppScope(
          session: session,
          aiSettings: aiSettings,
          navigation: navigation,
          storage: storage,
          child: MaterialApp(
            theme: AppTheme.build(
              palette: MedNexoPalette.clinicalTeal,
              brightness: Brightness.light,
            ),
            onGenerateRoute: const AppRouter(enableAiCapture: false).onGenerateRoute,
            home: NotebookScreen(
              templateId: soap.id,
              autosaveDebounce: const Duration(milliseconds: 50),
            ),
          ),
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
      await tester.pumpAndSettle();

      // Analizar texto y abrir Vista previa.
      await tester.enterText(
        find.byKey(const ValueKey('notebook_paste_field')),
        'Motivo: tos seca persistente',
      );
      await tester.tap(find.byKey(const ValueKey('notebook_analyze_button')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('notebook_preview_button')));
      await tester.pumpAndSettle();
      expect(find.text('Vista previa y corrección'), findsOneWidget);

      // Editar inline y volver a la libreta sin guardar todavía.
      await tester.enterText(
        find.byKey(const ValueKey('preview_title_field')),
        'Consulta respiratoria',
      );
      await tester.enterText(
        find.byKey(const ValueKey('field_motivo_consulta')),
        'Tos seca de 2 semanas',
      );
      await tester.tap(find.byKey(const ValueKey('preview_back_to_notebook')));
      await tester.pumpAndSettle();

      // De vuelta en la libreta, el título se conservó y al reabrir Vista previa
      // la edición del campo sigue intacta.
      expect(find.text('Libreta inteligente'), findsOneWidget);
      expect(find.text('Consulta respiratoria'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('notebook_preview_button')));
      await tester.pumpAndSettle();
      expect(find.text('Tos seca de 2 semanas'), findsOneWidget);

      // Guardar borrador desde Vista previa persiste en SQLite.
      await tester.tap(find.byKey(const ValueKey('preview_save_draft_button')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pumpAndSettle();

      final savedNotes = await storage.noteRepository!.listNotes();
      expect(savedNotes, hasLength(1));
      expect(savedNotes.single.title, 'Consulta respiratoria');
      expect(
        savedNotes.single.valueByKey('motivo_consulta')?.value,
        'Tos seca de 2 semanas',
      );
    });
  });
}
