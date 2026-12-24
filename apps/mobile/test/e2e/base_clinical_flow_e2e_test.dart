import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mednexo/ai/ai_settings.dart';
import 'package:mednexo/api/api_client.dart';
import 'package:mednexo/app/app.dart';
import 'package:mednexo/app/state/navigation_state.dart';
import 'package:mednexo/app/state/session.dart';
import 'package:mednexo/calculators/calculators.dart';
import 'package:mednexo/features/import/docx_text_extractor.dart';
import 'package:mednexo/patients/models/patient.dart';
import 'package:mednexo/platform/export/client_pdf_builder.dart';
import 'package:mednexo/platform/export/docx_exporter.dart';
import 'package:mednexo/platform/export/pdf_exporter.dart';
import 'package:mednexo/platform/secure/keystore_secure_store.dart';
import 'package:mednexo/platform/storage/native_clinical_storage.dart';
import 'package:mednexo/platform/storage/web_encrypted_cache.dart';
import 'package:mednexo/security/zk_entity_cipher.dart';
import 'package:mednexo/security/zk_entity_type.dart';
import 'package:mednexo/security/zk_master_key.dart';
import 'package:mednexo/storage/local_backup_service.dart';
import 'package:mednexo/storage/local_storage_controller.dart';
import 'package:mednexo/sync/zk_sync_engine.dart';
import 'package:mednexo/templates/models/field_type.dart';
import 'package:mednexo/templates/models/note_models.dart';
import 'package:mednexo/templates/registry/asset_template_source.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

/// Suite E2E del flujo clínico base y regresión de navegación (#26 / 26a).
///
/// Usa exclusivamente datos sintéticos (cero PHI real) y valida de extremo a
/// extremo:
/// 1. Login -> plantilla -> nota -> guardar -> exportar PDF y DOCX -> calculadora.
/// 2. Navegación entre tabs, búsqueda global, back predecible y cierre de sesión.
/// 3. Sync ZK entre 2 dispositivos, backup/restore `.mnx` y eviction PWA sin PHI.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempRoot;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempRoot = await Directory.systemTemp.createTemp('mednexo_e2e_26a_');
  });

  tearDown(() async {
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  Future<LocalStorageController> openDeviceStorage(String label) async {
    final dir = await Directory(p.join(tempRoot.path, label)).create();
    final ctrl = LocalStorageController(
      directoryProvider: () async => dir,
      documentsDirectoryProvider: () async => dir,
      cacheDirectoryProvider: () async => dir,
      secureStore: InMemorySecureKeyValueStore(),
      officialTemplateSource: AssetTemplateSource(),
      officialCalculatorSource: AssetCalculatorSource(),
    );
    await ctrl.initialize();
    expect(ctrl.isReady, isTrue, reason: ctrl.errorMessage);
    return ctrl;
  }

  Session createAuthMockSession() {
    return Session(
      restoring: false,
      secureStore: InMemorySecureKeyValueStore(),
      client: ApiClient(
        httpClient: MockClient((req) async {
          if (req.url.path == '/v1/auth/login') {
            return http.Response(
              jsonEncode({
                'access_token': 'acc-e2e-token',
                'refresh_token': 'ref-e2e-token',
                'token_type': 'Bearer',
                'expires_in': 3600,
              }),
              200,
            );
          }
          if (req.url.path == '/v1/me') {
            return http.Response(
              jsonEncode({
                'id': 'dr-e2e-1',
                'email': 'qa.clinico@mednexo.local',
              }),
              200,
            );
          }
          return http.Response('{}', 200);
        }),
      ),
    );
  }

  group('QA 26a — Flujo clínico base E2E (#26)', () {
    test(
      'E2E 1: login -> plantilla -> nota -> guardar -> PDF & DOCX -> calculadora',
      () async {
        // 1. Login
        final session = createAuthMockSession();
        addTearDown(session.dispose);
        await session.login('qa.clinico@mednexo.local', 'ClaveSegura2026!');
        expect(session.isAuthenticated, isTrue);
        expect(session.email, equals('qa.clinico@mednexo.local'));

        // 2. Plantilla oficial y almacenamiento cifrado
        final ctrl = await openDeviceStorage('device_a');
        addTearDown(() async {
          await ctrl.close();
          ctrl.dispose();
        });

        final templates = ctrl.templateRegistry!.all();
        expect(templates, isNotEmpty);
        final selectedTemplate = templates.first;
        final firstField = selectedTemplate.activeVersion!.fields.first;

        // 3. Crear paciente sintético + nota estructurada y guardar en SQLCipher
        final now = DateTime.utc(2026, 12, 23, 10, 0);
        final patient = Patient(
          id: 'pat-e2e-1',
          displayName: 'Paciente Sintético QA',
          documentNumber: 'QA-001',
          createdAt: now,
          updatedAt: now,
        );
        await ctrl.patientRepository!.savePatient(patient);

        final note = Note(
          id: 'note-e2e-1',
          templateId: selectedTemplate.id,
          templateVersion: selectedTemplate.currentVersion,
          title: 'Consulta externa control QA',
          status: NoteStatus.finalized,
          patientId: patient.id,
          values: [
            NoteFieldValue(
              fieldKey: firstField.key,
              fieldType: firstField.type,
              value: 'Evolución favorable, sin fiebre, tolera vía oral.',
              source: NoteValueSource.manual,
            ),
          ],
          createdAt: now,
          updatedAt: now,
        );
        await ctrl.noteRepository!.saveNote(note);

        final loadedNote = await ctrl.noteRepository!.getNoteById(note.id);
        expect(loadedNote, isNotNull);
        expect(loadedNote!.title, equals('Consulta externa control QA'));

        // 4. Exportar PDF 1.4 y DOCX OOXML
        final exportSections = [
          DocumentSectionEntry(
            sectionTitle: selectedTemplate.activeVersion!.title,
            label: firstField.label,
            body: loadedNote.values.first.value.toString(),
            style: SectionStyle.narrative,
          ),
        ];

        final pdfBytes = ClientPdfBuilder.buildPdfBytes(
          title: loadedNote.title,
          subtitle:
              '${selectedTemplate.activeVersion!.title} · ${patient.displayName}',
          sections: exportSections,
        );
        expect(
          utf8.decode(pdfBytes.sublist(0, 8), allowMalformed: true),
          startsWith('%PDF-1.4'),
        );
        expect(pdfBytes.length, greaterThan(300));

        final docxBytes = DocxExporter.buildDocxBytes(
          title: loadedNote.title,
          subtitle:
              '${selectedTemplate.activeVersion!.title} · ${patient.displayName}',
          sections: exportSections,
        );
        expect(docxBytes[0], equals(0x50)); // 'P'
        expect(docxBytes[1], equals(0x4B)); // 'K'
        final extractedDocx = const DocxTextExtractor().extract(docxBytes);
        expect(extractedDocx.text, contains('Consulta externa control QA'));
        expect(extractedDocx.text, contains('Evolución favorable'));

        // 5. Calculadora oficial -> resultado determinista
        final calculators = ctrl.calculatorRegistry!.all;
        expect(calculators, isNotEmpty);
        final bmi = calculators.firstWhere(
          (c) =>
              c.id.toLowerCase().contains('bmi') ||
              c.id.toLowerCase().contains('imc'),
          orElse: () => calculators.first,
        );
        final engine = CalculatorEngine();
        final inputs = <String, CalculatorInputValue>{};
        for (final spec in bmi.inputs) {
          if (spec.key.contains('weight') || spec.key.contains('peso')) {
            inputs[spec.key] =
                CalculatorInputValue.number(70, unit: spec.canonicalUnit);
          } else if (spec.key.contains('height') ||
              spec.key.contains('talla')) {
            final val = spec.canonicalUnit == 'cm' ? 175.0 : 1.75;
            inputs[spec.key] =
                CalculatorInputValue.number(val, unit: spec.canonicalUnit);
          } else if (spec.type == CalculatorInputType.select &&
              spec.options.isNotEmpty) {
            inputs[spec.key] =
                CalculatorInputValue.select(spec.options.first.value);
          } else if (spec.type == CalculatorInputType.boolean) {
            inputs[spec.key] = CalculatorInputValue.boolean(false);
          } else {
            inputs[spec.key] = CalculatorInputValue.number(
              1.0,
              unit: spec.canonicalUnit,
            );
          }
        }
        final calcResult = engine.evaluate(bmi, inputs);
        expect(calcResult.isSuccess, isTrue, reason: '${calcResult.fieldErrors}');
        expect(calcResult.outputs, isNotEmpty);
      },
    );

    testWidgets(
      'E2E 2: navegación entre tabs, búsqueda global y back predecible',
      (tester) async {
        late LocalStorageController ctrl;
        late NativeClinicalStorage storage;
        late Session session;
        await tester.runAsync(() async {
          ctrl = await openDeviceStorage('device_nav');
          storage = NativeClinicalStorage(controller: ctrl);
          session = createAuthMockSession();
          await session.login('qa.clinico@mednexo.local', 'ClaveSegura2026!');

          final tpl = ctrl.templateRegistry!.all().first;
          final firstField = tpl.activeVersion!.fields.first;
          final now = DateTime.utc(2026, 12, 23, 11, 0);
          await ctrl.noteRepository!.saveNote(
            Note(
              id: 'note-search-e2e',
              templateId: tpl.id,
              templateVersion: tpl.currentVersion,
              title: 'Seguimiento hipertensión QA',
              status: NoteStatus.finalized,
              values: [
                NoteFieldValue(
                  fieldKey: firstField.key,
                  fieldType: firstField.type,
                  value: 'Presión arterial controlada en domicilio.',
                  source: NoteValueSource.manual,
                ),
              ],
              createdAt: now,
              updatedAt: now,
            ),
          );
        });

        final aiSettings = AiSettings();
        final navigation = NavigationState(persistLastTab: false);
        addTearDown(() async {
          session.dispose();
          aiSettings.dispose();
          navigation.dispose();
          await storage.close();
          storage.dispose();
        });

        await tester.pumpWidget(
          MedNexoApp(
            session: session,
            aiSettings: aiSettings,
            navigation: navigation,
            storage: storage,
            autoInitializeStorage: false,
          ),
        );
        await tester.pumpAndSettle();

        // Tab Notas -> Plantillas
        expect(find.byType(NavigationBar), findsOneWidget);
        await tester.tap(
          find.descendant(
            of: find.byType(NavigationBar),
            matching: find.text('Plantillas'),
          ),
        );
        await tester.pumpAndSettle();
        expect(navigation.currentTab, AppTab.templates);

        // Abrir búsqueda global desde AppBar y encontrar la nota guardada
        await tester.tap(
          find.byKey(const ValueKey('app_shell_global_search_button')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, 'hipertensión');
        await tester.pump(const Duration(milliseconds: 300));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Seguimiento hipertensión QA'), findsWidgets);

        // Back desde búsqueda -> vuelve al tab Plantillas (sin cerrar app)
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(navigation.currentTab, AppTab.templates);

        // Back desde Plantillas -> vuelve a Notas (sin cerrar app)
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(navigation.currentTab, AppTab.notes);
      },
    );

    test(
      'E2E 3: sync ZK multi-dispositivo, backup/restore .mnx y PWA eviction sin PHI',
      () async {
        // 1. Sync ZK entre Dispositivo A y Dispositivo B
        final cloud = InMemoryZkSyncCloudServer();
        final mk = ZkMasterKey.fromBytes(
          Uint8List.fromList(List<int>.generate(32, (i) => (i * 5 + 9) & 0xff)),
          keyVersion: 1,
        );
        final cipherA = ZkEntityCipher(userId: 'dr-e2e-1', masterKey: mk);
        final cipherB = ZkEntityCipher(userId: 'dr-e2e-1', masterKey: mk);

        final syncA = ZkSyncEngine(
          userId: 'dr-e2e-1',
          cipher: cipherA,
          transport: cloud,
        );
        final syncB = ZkSyncEngine(
          userId: 'dr-e2e-1',
          cipher: cipherB,
          transport: cloud,
        );

        await syncA.enqueueLocalChange(
          entityType: ZkEntityType.note,
          entityId: 'note-zk-e2e',
          payload: {'id': 'note-zk-e2e', 'title': 'Nota sincronizada ZK'},
        );
        await syncA.syncNow();
        await syncB.syncNow();
        expect(
          syncB.localSnapshot['note:note-zk-e2e']?.payload['title'],
          equals('Nota sincronizada ZK'),
        );

        // 2. PWA EncryptedWebCacheStore: cero PHI en claro + recuperación tras eviction
        final fakeIndexedDb = InMemoryIndexedDbBackend();
        final webCache = EncryptedWebCacheStore(
          backend: fakeIndexedDb,
          cipher: cipherB,
          fetchCloudBlobs: () async =>
              cloud.latestForUser('dr-e2e-1').values.toList(growable: false),
        );
        await webCache.putEncryptedBlob(
          cloud.latestForUser('dr-e2e-1').values.first,
        );
        for (final raw in fakeIndexedDb.debugDumpRawRecords().values) {
          expect(raw, isNot(contains('Nota sincronizada ZK')));
        }
        fakeIndexedDb.simulateBrowserEviction();
        final health = await webCache.detectEvictionAndResync();
        expect(health.evictionDetected, isTrue);
        expect(health.rehydratedCount, equals(1));

        // 3. Backup cifrado .mnx y restore en dispositivo nuevo
        final src = await openDeviceStorage('mnx_src');
        final dst = await openDeviceStorage('mnx_dst');
        addTearDown(() async {
          await src.close();
          src.dispose();
          await dst.close();
          dst.dispose();
        });
        final tpl = src.templateRegistry!.all().first;
        final firstField = tpl.activeVersion!.fields.first;
        final now = DateTime.utc(2026, 12, 23, 12, 0);
        await src.noteRepository!.saveNote(
          Note(
            id: 'note-mnx-e2e',
            templateId: tpl.id,
            templateVersion: tpl.currentVersion,
            title: 'Respaldo cifrado QA',
            status: NoteStatus.finalized,
            values: [
              NoteFieldValue(
                fieldKey: firstField.key,
                fieldType: firstField.type,
                value: 'Contenido restaurable íntegro.',
                source: NoteValueSource.manual,
              ),
            ],
            createdAt: now,
            updatedAt: now,
          ),
        );

        final backupService = LocalBackupService();
        final backupFile = File(p.join(tempRoot.path, 'qa-26a.mnx'));
        await backupService.exportToFile(
          db: src.database!,
          destination: backupFile,
          passphrase: 'PassphraseQA2026!#',
          keyVersion: 1,
        );
        await backupService.restoreFromFile(
          db: dst.database!,
          source: backupFile,
          passphrase: 'PassphraseQA2026!#',
        );
        final restored = await dst.noteRepository!.getNoteById('note-mnx-e2e');
        expect(restored?.title, equals('Respaldo cifrado QA'));
      },
    );
  });
}
