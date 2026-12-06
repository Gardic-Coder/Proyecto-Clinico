import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/app/state/app_scope.dart';
import 'package:mednexo/features/notes/note_editor_screen.dart';
import 'package:mednexo/features/notes/notes_screen.dart';
import 'package:mednexo/features/patients/patient_timeline_screen.dart';
import 'package:mednexo/patients/models/encounter.dart';
import 'package:mednexo/patients/models/patient.dart';
import 'package:mednexo/patients/state/active_patient_controller.dart';
import 'package:mednexo/calculators/registry/asset_calculator_source.dart';
import 'package:mednexo/platform/secure/keystore_secure_store.dart';
import 'package:mednexo/storage/local_storage_controller.dart';
import 'package:mednexo/templates/models/note_models.dart';
import 'package:mednexo/templates/models/template_models.dart';
import 'package:mednexo/templates/registry/asset_template_source.dart';

class _AssetSoapSource implements OfficialTemplateSource {
  @override
  Future<List<Template>> loadSeedTemplates() async {
    final raw = File('assets/templates/soap.json').readAsStringSync();
    return [Template.fromJsonString(raw)];
  }
}

void main() {
  group('ActivePatientController', () {
    final patient = Patient(
      id: 'p1',
      displayName: 'Ana María Pérez',
      firstNames: 'Ana María',
      lastNames: 'Pérez',
      documentNumber: 'V-12345678',
      phone: '0414-555-0101',
      email: 'ana@example.com',
      createdAt: DateTime.utc(2026, 12, 1),
      updatedAt: DateTime.utc(2026, 12, 1),
    );

    test('selecciona, expone identificadores y limpia', () {
      final controller = ActivePatientController();
      expect(controller.hasPatient, isFalse);

      controller.select(patient);
      expect(controller.patientId, 'p1');
      expect(controller.hasPatient, isTrue);
      expect(
        controller.knownIdentifiers,
        containsAll([
          'Ana María Pérez',
          'V-12345678',
          '0414-555-0101',
          'ana@example.com',
        ]),
      );

      controller.clear();
      expect(controller.hasPatient, isFalse);
    });

    test('redacta identificadores conocidos sin distinguir mayúsculas', () {
      final controller = ActivePatientController()..select(patient);

      final redacted = controller.redactKnownIdentifiers(
        'La patient ana maría pérez con cédula V-12345678 llamó al 0414-555-0101.',
      );

      expect(redacted, isNot(contains('ana maría pérez')));
      expect(redacted, isNot(contains('V-12345678')));
      expect(redacted, isNot(contains('0414-555-0101')));
      expect('[PACIENTE]'.allMatches(redacted).length, greaterThanOrEqualTo(3));
    });
  });

  group('Paciente activo y timeline', () {
    late Directory tempDir;
    late LocalStorageController storage;
    late Patient patientA;
    late Patient patientB;
    late Template soap;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('mednexo_patient_208_');
      storage = LocalStorageController(
        directoryProvider: () async => tempDir,
        secureStore: InMemorySecureKeyValueStore(),
        officialTemplateSource: _AssetSoapSource(),
        officialCalculatorSource: const InMemoryOfficialCalculatorSource([]),
      );
      await storage.initialize();
      soap = storage.templateRegistry!.all().first;

      final now = DateTime.utc(2026, 12, 4, 10);
      patientA = Patient(
        id: 'patient-A',
        displayName: 'Ana Pérez',
        documentNumber: 'V-111',
        createdAt: now,
        updatedAt: now,
      );
      patientB = Patient(
        id: 'patient-B',
        displayName: 'Luis Gómez',
        documentNumber: 'V-222',
        createdAt: now,
        updatedAt: now,
      );
      await storage.patientRepository!.savePatient(patientA);
      await storage.patientRepository!.savePatient(patientB);

      final noteRepo = storage.noteRepository!;
      await noteRepo.saveNote(
        Note(
          id: 'note-A',
          patientId: patientA.id,
          templateId: soap.id,
          templateVersion: soap.activeVersion!.version,
          title: 'Nota de Ana',
          status: NoteStatus.draft,
          values: const [],
          createdAt: now,
          updatedAt: now,
        ),
      );
      await noteRepo.saveNote(
        Note(
          id: 'note-B',
          patientId: patientB.id,
          templateId: soap.id,
          templateVersion: soap.activeVersion!.version,
          title: 'Nota de Luis',
          status: NoteStatus.draft,
          values: const [],
          createdAt: now,
          updatedAt: now,
        ),
      );

      final encounterRepo = storage.encounterRepository!;
      await encounterRepo.saveEncounter(
        Encounter(
          id: 'enc-A',
          patientId: patientA.id,
          occurredAt: now,
          type: EncounterType.outpatient,
          reason: 'Motivo de Ana',
          createdAt: now,
          updatedAt: now,
        ),
      );
      await encounterRepo.saveEncounter(
        Encounter(
          id: 'enc-B',
          patientId: patientB.id,
          occurredAt: now,
          type: EncounterType.outpatient,
          reason: 'Motivo de Luis',
          createdAt: now,
          updatedAt: now,
        ),
      );
      await noteRepo.saveNote(
        Note(
          id: 'note-A-enc',
          patientId: patientA.id,
          encounterId: 'enc-A',
          templateId: soap.id,
          templateVersion: soap.activeVersion!.version,
          title: 'Nota con episodio A',
          status: NoteStatus.finalized,
          values: const [],
          createdAt: now,
          updatedAt: now,
        ),
      );
    });

    tearDown(() async {
      await storage.close();
      storage.dispose();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    testWidgets('Notas solo muestra el paciente activo y permite cambiarlo',
        (tester) async {
      tester.view.physicalSize = const Size(900, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final active = ActivePatientController()..select(patientA);
      addTearDown(active.dispose);

      await tester.pumpWidget(
        StorageScope(
          storage: storage,
          child: ActivePatientScope(
            controller: active,
            child: const MaterialApp(home: NotesScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Nota de Ana'), findsOneWidget);
      expect(find.text('Nota de Luis'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('clear_active_patient')));
      await tester.pumpAndSettle();
      expect(find.text('Nota de Ana'), findsOneWidget);
      expect(find.text('Nota de Luis'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('active_patient_selector')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Luis Gómez'));
      await tester.pumpAndSettle();

      expect(active.patientId, patientB.id);
      expect(find.text('Nota de Ana'), findsNothing);
      expect(find.text('Nota de Luis'), findsOneWidget);
    });

    testWidgets('timeline aísla notas y encuentros por paciente',
        (tester) async {
      tester.view.physicalSize = const Size(900, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        StorageScope(
          storage: storage,
          child: MaterialApp(
            home: PatientTimelineScreen(patientId: patientA.id),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Ana Pérez'), findsWidgets);
      expect(find.text('Nota con episodio A'), findsOneWidget);
      expect(find.text('Nota de Ana'), findsOneWidget);
      expect(find.textContaining('Motivo de Ana'), findsOneWidget);

      expect(find.text('Nota de Luis'), findsNothing);
      expect(find.textContaining('Motivo de Luis'), findsNothing);
      expect(find.text('Luis Gómez'), findsNothing);
    });

    testWidgets('una nota nueva hereda el patientId activo', (tester) async {
      tester.view.physicalSize = const Size(900, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        StorageScope(
          storage: storage,
          child: MaterialApp(
            home: NoteEditorScreen(
              templateId: soap.id,
              patientId: patientA.id,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextFormField).first,
        'Nota vinculada a Ana',
      );
      await tester.tap(find.text('Guardar'));
      await tester.pumpAndSettle();

      final notes = await storage.noteRepository!.listNotes(
        patientId: patientA.id,
      );
      expect(
        notes.map((n) => n.title),
        contains('Nota vinculada a Ana'),
      );
      expect(
        notes.firstWhere((n) => n.title == 'Nota vinculada a Ana').patientId,
        patientA.id,
      );
    });
  });
}
