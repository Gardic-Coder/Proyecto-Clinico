import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/ai/ai_settings.dart';
import 'package:mednexo/ai/field_mapping.dart';
import 'package:mednexo/app/router/app_router.dart';
import 'package:mednexo/app/state/app_scope.dart';
import 'package:mednexo/app/state/navigation_state.dart';
import 'package:mednexo/app/state/session.dart';
import 'package:mednexo/calculators/registry/asset_calculator_source.dart';
import 'package:mednexo/design_system/design_system.dart';
import 'package:mednexo/features/notebook/notebook_controller.dart';
import 'package:mednexo/features/notebook/notebook_screen.dart';
import 'package:mednexo/patients/models/patient.dart';
import 'package:mednexo/platform/secure/keystore_secure_store.dart';
import 'package:mednexo/storage/local_storage_controller.dart';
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

Note _newNote(TemplateVersion version) {
  final now = DateTime.utc(2026, 12, 6);
  return Note(
    id: 'note-review-1',
    patientId: kPlaceholderPatientId,
    templateId: version.templateId,
    templateVersion: version.version,
    contractVersion: kNoteContractVersion,
    title: 'Nota de prueba',
    status: NoteStatus.draft,
    values: const [],
    createdAt: now,
    updatedAt: now,
  );
}

class _FixedSuggestionBackend implements FieldMapBackend {
  const _FixedSuggestionBackend({required this.suggestions});

  final List<FieldMapSuggestion> suggestions;

  @override
  bool get requiresNetwork => false;

  @override
  String get id => 'heuristic-test';

  @override
  Set<FieldMapCapability> get capabilities =>
      const {FieldMapCapability.heuristic};

  @override
  Future<FieldMapResult> map(FieldMapRequest request) async {
    return FieldMapResult(
      suggestions: suggestions,
      unmappedFragments: const [],
      latencyUs: 12500,
      backendId: id,
    );
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('NotebookController — revisión texto → campos (#30)', () {
    test('aceptar, editar texto y descartar fragmento actualizan la nota y soportan undo/redo', () async {
      final soap = _loadSoapVersion();
      final now = DateTime.utc(2026, 12, 6);
      final frag = NoteFragment(
        id: 'frag-1',
        noteId: 'note-review-1',
        text: 'Cefalea frontal moderada',
        source: NoteFragmentSource.ocr,
        orderIndex: 0,
        revision: 1,
        createdAt: now,
        updatedAt: now,
      );
      final backend = _FixedSuggestionBackend(
        suggestions: const [
          FieldMapSuggestion(
            fieldKey: 'motivo_consulta',
            value: 'Cefalea frontal moderada',
            confidence: 0.65, // debajo de reviewThreshold (0.70) -> needsReview
            strategy: 'heuristic',
            fragmentId: 'frag-1',
          ),
        ],
      );

      final controller = NotebookController(
        note: _newNote(soap),
        template: soap,
        fragments: [frag],
        backend: backend,
      );
      addTearDown(controller.dispose);

      await controller.analyze();
      expect(controller.fragmentNeedsReview(controller.fragments.single), isTrue);
      expect(controller.provenanceLabelFor(controller.fragments.single), 'Local · OCR');

      // Aceptar sugerencia asigna el campo y limpia needsReview.
      controller.acceptSuggestion('frag-1');
      expect(controller.fragments.single.fieldKey, 'motivo_consulta');
      expect(controller.fragmentNeedsReview(controller.fragments.single), isFalse);
      expect(
        controller.note.valueByKey('motivo_consulta')?.value,
        'Cefalea frontal moderada',
      );

      // Editar texto del fragmento actualiza inmediatamente el campo derivado.
      controller.editFragmentText('frag-1', 'Cefalea frontal intensa de 48 h');
      expect(
        controller.note.valueByKey('motivo_consulta')?.value,
        'Cefalea frontal intensa de 48 h',
      );

      // Descartar fragmento lo elimina y limpia el campo derivado.
      controller.discardFragment('frag-1');
      expect(controller.fragments, isEmpty);
      expect(controller.note.valueByKey('motivo_consulta'), isNull);

      // Undo restaura el fragmento descartado.
      expect(controller.undo(), isTrue);
      expect(controller.fragments, hasLength(1));
      expect(
        controller.note.valueByKey('motivo_consulta')?.value,
        'Cefalea frontal intensa de 48 h',
      );
    });

    test('ingestFragments rehidrata PII en RAM, registra procedencia servidor y es idempotente', () async {
      final soap = _loadSoapVersion();
      final now = DateTime.utc(2026, 12, 6);
      final controller = NotebookController(
        note: _newNote(soap),
        template: soap,
        fragments: const [],
      );
      addTearDown(controller.dispose);

      final incoming = [
        NoteFragment(
          id: 'job-1-f0',
          noteId: 'temp',
          text: 'Paciente [PACIENTE_1] refiere dolor torácico',
          source: NoteFragmentSource.ocr,
          orderIndex: 0,
          revision: 1,
          createdAt: now,
          updatedAt: now,
        ),
        NoteFragment(
          id: 'job-1-f1',
          noteId: 'temp',
          text: 'TA 140/90',
          source: NoteFragmentSource.ocr,
          orderIndex: 1,
          revision: 1,
          createdAt: now,
          updatedAt: now,
        ),
      ];

      final precomputed = FieldMapResult(
        suggestions: const [
          FieldMapSuggestion(
            fieldKey: 'motivo_consulta',
            value: 'Paciente [PACIENTE_1] refiere dolor torácico',
            confidence: 0.92,
            strategy: 'server',
            fragmentId: 'job-1-f0',
          ),
          FieldMapSuggestion(
            fieldKey: 'ta_sistolica',
            value: 140,
            confidence: 0.95,
            strategy: 'server',
            fragmentId: 'job-1-f1',
          ),
        ],
        unmappedFragments: const [],
        latencyUs: 25000,
        backendId: 'server-rag-v1',
      );

      final added1 = await controller.ingestFragments(
        incoming,
        precomputedMap: precomputed,
        piiMapping: const {'[PACIENTE_1]': 'Ana Pérez'},
        usedServer: true,
      );
      expect(added1, 2);
      expect(controller.fragments.first.text, contains('Ana Pérez'));
      expect(controller.fragments.first.text, isNot(contains('[PACIENTE_1]')));
      expect(controller.isServerProvenance('job-1-f0'), isTrue);
      expect(
        controller.provenanceLabelFor(controller.fragments.first),
        'Servidor · OCR',
      );
      expect(controller.note.valueByKey('ta_sistolica')?.value, 140);

      // Reintento con mismos IDs: idempotente, cero duplicados.
      final added2 = await controller.ingestFragments(
        incoming,
        precomputedMap: precomputed,
        piiMapping: const {'[PACIENTE_1]': 'Ana Pérez'},
        usedServer: true,
      );
      expect(added2, 0);
      expect(controller.fragments, hasLength(2));
    });
  });

  testWidgets('NotebookScreen permite filtrar, editar y descartar fragmentos con undo', (tester) async {
    final tempDir = Directory.systemTemp.createTempSync('mednexo_review_ui_');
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

    await tester.enterText(
      find.byKey(const ValueKey('notebook_paste_field')),
      'Motivo: dolor lumbar\nTexto ambiguo suelto',
    );
    await tester.tap(find.byKey(const ValueKey('notebook_analyze_button')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
    await tester.pumpAndSettle();

    // Chips de filtro y badge de procedencia visibles.
    expect(find.byKey(const ValueKey('notebook_filter_all')), findsOneWidget);
    expect(find.byKey(const ValueKey('notebook_filter_review')), findsOneWidget);
    expect(find.text('Local · Manual'), findsWidgets);

    // Editar texto del primer fragmento.
    await tester.tap(find.byTooltip('Editar fragmento').first);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('fragment_edit_text_field')),
      'Motivo: dolor lumbar agudo',
    );
    await tester.tap(find.byKey(const ValueKey('fragment_edit_save_button')));
    await tester.pumpAndSettle();
    expect(find.text('Motivo: dolor lumbar agudo'), findsOneWidget);

    // Descartar primer fragmento y recuperar con Deshacer.
    await tester.tap(find.byTooltip('Descartar fragmento').first);
    await tester.pumpAndSettle();
    expect(find.text('Motivo: dolor lumbar agudo'), findsNothing);

    await tester.tap(find.text('Deshacer'));
    await tester.pumpAndSettle();
    expect(find.text('Motivo: dolor lumbar agudo'), findsOneWidget);
  });
}
