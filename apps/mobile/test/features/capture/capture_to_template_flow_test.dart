import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/ai/ai_settings.dart';
import 'package:mednexo/ai/ingestion/ingestion_models.dart';
import 'package:mednexo/app/router/app_router.dart';
import 'package:mednexo/app/state/app_scope.dart';
import 'package:mednexo/app/state/navigation_state.dart';
import 'package:mednexo/app/state/session.dart';
import 'package:mednexo/calculators/registry/asset_calculator_source.dart';
import 'package:mednexo/design_system/design_system.dart';
import 'package:mednexo/features/capture/capture_to_template_flow.dart';
import 'package:mednexo/features/capture/page_train/page_train_models.dart';
import 'package:mednexo/features/import/document_import_models.dart';
import 'package:mednexo/features/notebook/notebook_screen.dart';
import 'package:mednexo/features/notes/note_editor_screen.dart';
import 'package:mednexo/features/notes/notes_screen.dart';
import 'package:mednexo/platform/secure/keystore_secure_store.dart';
import 'package:mednexo/storage/local_storage_controller.dart';
import 'package:mednexo/templates/models/note_fragment.dart';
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

PageTrainResult _samplePageTrain() {
  return const PageTrainResult(
    elapsedMs: 420,
    pages: [
      PageOcrPageResult(
        page: 1,
        name: 'hoja-1.jpg',
        text: 'Motivo de consulta: cefalea intensa de 2 días\nTA: 140/90 mmHg',
        latencyMs: 210,
        fragments: [
          PageOcrFragment(
            page: 1,
            text: 'Motivo de consulta: cefalea intensa de 2 días',
            confidence: 0.94,
          ),
          PageOcrFragment(
            page: 1,
            text: 'TA: 140/90 mmHg',
            confidence: 0.91,
          ),
        ],
      ),
      PageOcrPageResult(
        page: 2,
        name: 'hoja-2.jpg',
        text: 'Plan: reposo, losartán 50 mg y control en 7 días',
        latencyMs: 210,
        fragments: [
          PageOcrFragment(
            page: 2,
            text: 'Plan: reposo, losartán 50 mg y control en 7 días',
            confidence: 0.92,
          ),
        ],
      ),
    ],
  );
}

ImportedDocument _sampleDocument() {
  return const ImportedDocument(
    fileName: 'evolucion.pdf',
    format: DocumentImportFormat.pdf,
    pages: [
      ImportedDocumentPage(
        page: 0,
        text: 'Impresión diagnóstica: crisis hipertensiva leve',
        usedOcr: false,
      ),
    ],
  );
}

Widget _wrapApp({
  required LocalStorageController storage,
  required Session session,
  required AiSettings aiSettings,
  required NavigationState navigation,
  required Widget home,
}) {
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
      onGenerateRoute: const AppRouter(enableAiCapture: false).onGenerateRoute,
      home: home,
    ),
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('CaptureToTemplateCoordinator (#31)', () {
    test('foto multipágina, documento PDF y dictado pasan por el mismo orquestador', () async {
      final soap = _loadSoapVersion();
      const coordinator = CaptureToTemplateCoordinator();

      final photoRes = await coordinator.runFromPageTrainResult(
        result: _samplePageTrain(),
        template: soap,
        noteId: 'note-1',
        jobId: 'job-photo-1',
      );
      expect(photoRes.isDone, isTrue);
      expect(photoRes.fragments, hasLength(3));
      expect(photoRes.fragments.every((f) => f.source == NoteFragmentSource.ocr), isTrue);
      expect(photoRes.fieldMap, isNotNull);
      expect(photoRes.fieldMap!.suggestions, isNotEmpty);

      // Reintentar con mismo jobId produce los mismos IDs deterministas.
      final photoRetry = await coordinator.runFromPageTrainResult(
        result: _samplePageTrain(),
        template: soap,
        noteId: 'note-1',
        jobId: 'job-photo-1',
      );
      expect(
        photoRetry.fragments.map((f) => f.id).toList(),
        photoRes.fragments.map((f) => f.id).toList(),
      );

      final docRes = await coordinator.runFromDocumentImport(
        document: _sampleDocument(),
        template: soap,
        noteId: 'note-1',
        jobId: 'job-doc-1',
      );
      expect(docRes.isDone, isTrue);
      expect(docRes.fragments, hasLength(1));
      expect(docRes.fragments.single.source, NoteFragmentSource.pdfImport);

      final textRes = await coordinator.runFromText(
        text: 'Motivo: fiebre vespertina',
        template: soap,
        noteId: 'note-1',
        jobId: 'job-text-1',
      );
      expect(textRes.isDone, isTrue);
      expect(textRes.fragments, hasLength(1));
    });

    test('cancelar no produce fragmentos', () async {
      final soap = _loadSoapVersion();
      const coordinator = CaptureToTemplateCoordinator();

      final cancelled = await coordinator.runFromPageTrainResult(
        result: _samplePageTrain(),
        template: soap,
        noteId: 'note-1',
        isCancelled: () => true,
      );
      expect(cancelled.status, IngestionStatus.cancelled);
      expect(cancelled.fragments, isEmpty);
    });
  });

  group('Flujo UI end-to-end captura → libreta → vista previa → nota (#31)', () {
    // Botón capture_photos_to_note_button removido temporalmente en beta v0.2.2 (9bba3f1).
    testWidgets(
      'desde NotesScreen captura fotos multipágina, revisa en vista previa y guarda',
      skip: true,
      (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('mednexo_flow_notes_');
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

      await tester.pumpWidget(
        _wrapApp(
          storage: storage,
          session: session,
          aiSettings: aiSettings,
          navigation: navigation,
          home: NotesScreen(
            enableAiCapture: false,
            onCapturePhotos: (_) async => _samplePageTrain(),
          ),
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
      await tester.pumpAndSettle();

      // El botón de captura de fotos está siempre disponible (100% on-device).
      await tester.tap(find.byKey(const ValueKey('capture_photos_to_note_button')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pumpAndSettle();

      // Abre NotebookScreen precargada con los fragmentos OCR y su procedencia.
      expect(find.text('Libreta inteligente'), findsOneWidget);
      expect(find.text('Local · OCR'), findsWidgets);
      expect(find.textContaining('cefalea intensa'), findsWidgets);

      // Pasa por Vista previa y guarda como borrador.
      await tester.tap(find.byKey(const ValueKey('notebook_preview_button')));
      await tester.pumpAndSettle();
      expect(find.text('Vista previa y corrección'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('preview_save_draft_button')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('preview_validation_banner')), findsNothing);
      expect(find.textContaining('No se pudo guardar'), findsNothing);
      expect(find.text('Vista previa y corrección'), findsNothing);

      // Vuelve a NotesScreen y la nota cifrada + sus 3 fragmentos quedaron persistidos.
      final notes = await storage.noteRepository!.listNotes();
      expect(notes, hasLength(1));
      final bundle = await storage.noteRepository!.getNoteWithFragments(notes.single.id);
      expect(bundle, isNotNull);
      expect(bundle!.fragments, hasLength(3));
      expect(
        bundle.note.valueByKey('motivo_consulta')?.value.toString().toLowerCase(),
        contains('cefalea'),
      );
    });

    testWidgets('desde NotebookScreen se pueden combinar fotos OCR y PDF/DOCX', (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('mednexo_flow_nb_');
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
        _wrapApp(
          storage: storage,
          session: session,
          aiSettings: aiSettings,
          navigation: navigation,
          home: NotebookScreen(
            templateId: soap.id,
            onCapturePhotos: (_) async => _samplePageTrain(),
            onImportDocument: (_) async => _sampleDocument(),
          ),
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('notebook_capture_photos_button')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
      await tester.pumpAndSettle();
      expect(find.text('Todos (3)'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('notebook_import_doc_button')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
      await tester.pumpAndSettle();
      expect(find.text('Todos (4)'), findsOneWidget);
    });

    testWidgets('desde NoteEditorScreen captura fotos, revisa en vista previa y llena los campos', (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('mednexo_flow_ed_');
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
        _wrapApp(
          storage: storage,
          session: session,
          aiSettings: aiSettings,
          navigation: navigation,
          home: NoteEditorScreen(
            templateId: soap.id,
            onCapturePhotos: (_) async => _samplePageTrain(),
          ),
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('editor_capture_photos_button')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pumpAndSettle();

      // Abre Vista previa y corrección con los campos mapeados desde las fotos.
      expect(find.text('Vista previa y corrección'), findsOneWidget);

      // Volver al editor aplica los valores en los campos del formulario.
      await tester.tap(find.byKey(const ValueKey('preview_back_to_notebook')));
      await tester.pumpAndSettle();

      final motivoField = tester.widget<TextFormField>(
        find.byKey(const ValueKey('field_motivo_consulta')),
      );
      expect(
        motivoField.controller?.text.toLowerCase(),
        contains('cefalea'),
      );
    });
  });
}
