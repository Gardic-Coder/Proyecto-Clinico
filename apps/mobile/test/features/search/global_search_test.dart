import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/app/router/app_routes.dart';
import 'package:mednexo/calculators/registry/asset_calculator_source.dart';
import 'package:mednexo/features/search/global_search_screen.dart';
import 'package:mednexo/features/search/global_search_service.dart';
import 'package:mednexo/patients/models/patient.dart';
import 'package:mednexo/platform/secure/keystore_secure_store.dart';
import 'package:mednexo/storage/local_storage_controller.dart';
import 'package:mednexo/templates/models/field_type.dart';
import 'package:mednexo/templates/models/note_models.dart';
import 'package:mednexo/templates/registry/asset_template_source.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('GlobalSearchService (#157)', () {
    test(
        'encuentra notas (FTS5), pacientes, plantillas y calculadoras en < 300 ms sin PII en telemetría',
        () async {
      final root = await Directory.systemTemp.createTemp('mednexo_search_');
      addTearDown(() async {
        if (await root.exists()) await root.delete(recursive: true);
      });
      final dir = await Directory(p.join(root.path, 'db')).create();

      final storage = LocalStorageController(
        directoryProvider: () async => dir,
        documentsDirectoryProvider: () async => dir,
        cacheDirectoryProvider: () async => dir,
        secureStore: InMemorySecureKeyValueStore(),
        officialTemplateSource: AssetTemplateSource(),
        officialCalculatorSource: AssetCalculatorSource(),
      );
      addTearDown(storage.dispose);
      await storage.initialize();
      expect(storage.isReady, isTrue, reason: storage.errorMessage);

      final now = DateTime.utc(2026, 12, 23, 16, 0);
      final patient = Patient(
        id: '01950f3a-0000-7000-8000-000000000701',
        displayName: 'Maria Sintetica Cardona',
        documentType: PatientDocumentType.cedula,
        documentNumber: 'V-77665544',
        createdAt: now,
        updatedAt: now,
      );
      await storage.patientRepository!.savePatient(patient);

      final tpl = storage.templateRegistry!.all().first;
      final note = Note(
        id: '01950f3a-0000-7000-8000-000000000702',
        patientId: patient.id,
        templateId: tpl.id,
        templateVersion: tpl.currentVersion,
        title: 'Control de cefalea y presión arterial',
        status: NoteStatus.finalized,
        values: const [
          NoteFieldValue(
            fieldKey: 'subjetivo',
            fieldType: FieldType.multiline,
            value: 'Refiere episodio de bradicardia nocturna',
          ),
        ],
        createdAt: now,
        updatedAt: now,
      );
      await storage.noteRepository!.saveNote(note);

      final telemetry = <GlobalSearchTelemetryEvent>[];
      final service = GlobalSearchService(
        storage: storage,
        onTelemetry: telemetry.add,
      );

      // 1. Nota por contenido (FTS5)
      final noteHits = await service.search('bradicardia');
      expect(noteHits.notes.map((n) => n.id), contains(note.id));
      expect(noteHits.latencyMs, lessThan(300));
      expect(noteHits.usedInMemoryFallback, isFalse);

      // Telemetría estrictamente PII-free
      final tJson = telemetry.last.toJson();
      expect(tJson['event'], 'global_search_executed');
      expect(tJson.toString(), isNot(contains('bradicardia')));
      expect(tJson.toString(), isNot(contains('Cardona')));

      // 2. Paciente por nombre y por documento
      final patientByName = await service.search('Cardona');
      expect(patientByName.patients.map((pt) => pt.id), contains(patient.id));

      final patientByDoc = await service.search('77665544');
      expect(patientByDoc.patients.map((pt) => pt.id), contains(patient.id));

      // 3. Plantilla por nombre
      final tplTitleToken = tpl.activeVersion!.title.split(' ').first;
      final tplHits = await service.search(tplTitleToken);
      expect(tplHits.templates, isNotEmpty);

      // 4. Calculadora por nombre/categoría
      final calc = storage.calculatorRegistry!.all.first;
      final calcHits = await service.search(calc.title.split(' ').first);
      expect(calcHits.calculators, isNotEmpty);
    });

    test('enriquece con búsqueda semántica DLC sin duplicar ni bloquear FTS5',
        () async {
      final now = DateTime.utc(2026, 12, 23);
      final semanticNote = Note(
        id: '01950f3a-0000-7000-8000-000000000801',
        patientId: kPlaceholderPatientId,
        templateId: 'soap',
        templateVersion: 1,
        title: 'Crisis hipertensiva',
        status: NoteStatus.finalized,
        values: const [],
        createdAt: now,
        updatedAt: now,
      );

      final service = GlobalSearchService(
        inMemoryNotes: [semanticNote],
        semanticNoteSearcher: (query, {int limit = 10}) async => [semanticNote],
      );

      final res = await service.search('presion elevada');
      expect(res.usedSemantic, isTrue);
      expect(res.notes.map((n) => n.id), [semanticNote.id]);
      expect(res.semanticNoteIds, contains(semanticNote.id));
    });

    test('en PWA busca descifrando en RAM sin índice plano persistente',
        () async {
      final now = DateTime.utc(2026, 12, 23);
      final webNote = Note(
        id: '01950f3a-0000-7000-8000-000000000850',
        patientId: '01950f3a-0000-7000-8000-000000000851',
        templateId: 'soap',
        templateVersion: 1,
        title: 'Evolución respiratoria',
        status: NoteStatus.draft,
        values: const [],
        createdAt: now,
        updatedAt: now,
      );
      final webPatient = Patient(
        id: '01950f3a-0000-7000-8000-000000000851',
        displayName: 'Carlos Sintetico Ruiz',
        documentNumber: 'V-11223344',
        createdAt: now,
        updatedAt: now,
      );

      final service = GlobalSearchService(
        storage: null,
        inMemoryNotes: [webNote],
        inMemoryPatients: [webPatient],
      );

      final hits = await service.search('respiratoria');
      expect(hits.usedInMemoryFallback, isTrue);
      expect(hits.notes.map((n) => n.id), [webNote.id]);

      final pHits = await service.search('Ruiz');
      expect(pHits.patients.map((pt) => pt.id), [webPatient.id]);
    });
  });

  testWidgets(
      'GlobalSearchScreen muestra accesos rápidos, agrupa resultados y navega directo',
      (tester) async {
    final now = DateTime.utc(2026, 12, 23);
    final note = Note(
      id: '01950f3a-0000-7000-8000-000000000901',
      patientId: '01950f3a-0000-7000-8000-000000000902',
      templateId: 'soap',
      templateVersion: 1,
      title: 'Ingreso neumonía basal',
      status: NoteStatus.finalized,
      values: const [],
      createdAt: now,
      updatedAt: now,
    );
    final patient = Patient(
      id: '01950f3a-0000-7000-8000-000000000902',
      displayName: 'Elena Sintetica Mora',
      documentNumber: 'V-55443322',
      createdAt: now,
      updatedAt: now,
    );

    final navigated = <String>[];
    final service = GlobalSearchService(
      inMemoryNotes: [note],
      inMemoryPatients: [patient],
    );

    await tester.pumpWidget(
      MaterialApp(
        onGenerateRoute: (settings) {
          navigated.add(settings.name ?? '');
          return MaterialPageRoute<void>(
            builder: (_) => Scaffold(body: Text('Destino: ${settings.name}')),
          );
        },
        home: GlobalSearchScreen(
          searchService: service,
          enableAiCapture: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Estado inicial muestra accesos rápidos y notas recientes
    expect(find.byKey(const ValueKey('quick_action_new_note')), findsOneWidget);
    expect(find.byKey(const ValueKey('quick_action_capture')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('quick_action_new_template')),
      findsOneWidget,
    );
    expect(find.text('Ingreso neumonía basal'), findsOneWidget);

    // Buscar y navegar directo al resultado de nota
    await tester.enterText(
      find.byKey(const ValueKey('global_search_input')),
      'neumonia',
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();

    expect(find.text('Notas (1)'), findsOneWidget);
    await tester.tap(find.text('Ingreso neumonía basal'));
    await tester.pumpAndSettle();

    expect(navigated, contains(AppRoutes.noteDetail));
  });
}
