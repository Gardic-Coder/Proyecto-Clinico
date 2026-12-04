import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/ai/ai_settings.dart';
import 'package:mednexo/api/models.dart';
import 'package:mednexo/app/app.dart';
import 'package:mednexo/app/state/navigation_state.dart';
import 'package:mednexo/app/state/session.dart';
import 'package:mednexo/calculators/calculators.dart';
import 'package:mednexo/storage/storage.dart';
import 'package:mednexo/templates/templates.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

const _testDek =
    '11223344556677889900aabbccddeeff11223344556677889900aabbccddeeff';

class _MemoryOfficialTemplateSource implements OfficialTemplateSource {
  const _MemoryOfficialTemplateSource(this.templates);

  final List<Template> templates;

  @override
  Future<List<Template>> loadSeedTemplates() async => templates;
}

class _MemoryOfficialCalculatorSource implements OfficialCalculatorSource {
  const _MemoryOfficialCalculatorSource(this.definitions);

  final List<CalculatorDefinition> definitions;

  @override
  Future<List<CalculatorDefinition>> loadOfficialCalculators() async =>
      definitions;
}

Template _buildSeedSoapTemplate({
  String title = 'Nota SOAP',
  bool includeExtraField = false,
}) {
  const tplId = '01950f3a-0000-7000-8000-000000000001';
  final created = DateTime.utc(2026, 1, 1);
  final fields = <FieldDefinition>[
    const FieldDefinition(
      key: 'motivo_consulta',
      label: 'Motivo de consulta',
      sectionKey: 's',
      order: 1,
      type: FieldType.text,
      required: true,
    ),
    const FieldDefinition(
      key: 'ta_sistolica',
      label: 'TA Sistólica',
      sectionKey: 'o',
      order: 2,
      type: FieldType.number,
      unit: 'mmHg',
    ),
    const FieldDefinition(
      key: 'fiebre',
      label: 'Presenta fiebre',
      sectionKey: 'o',
      order: 3,
      type: FieldType.boolean,
    ),
    const FieldDefinition(
      key: 'sintomas',
      label: 'Síntomas asociados',
      sectionKey: 'o',
      order: 4,
      type: FieldType.multiselect,
      options: [
        FieldOption(value: 'cefalea', label: 'Cefalea'),
        FieldOption(value: 'disnea', label: 'Disnea'),
      ],
    ),
    const FieldDefinition(
      key: 'fecha_inicio',
      label: 'Fecha inicio',
      sectionKey: 's',
      order: 5,
      type: FieldType.date,
    ),
    const FieldDefinition(
      key: 'hora_registro',
      label: 'Hora registro',
      sectionKey: 's',
      order: 6,
      type: FieldType.datetime,
    ),
    const FieldDefinition(
      key: 'conducta',
      label: 'Conducta',
      sectionKey: 'p',
      order: 7,
      type: FieldType.select,
      options: [
        FieldOption(value: 'ambulatorio', label: 'Ambulatorio'),
        FieldOption(value: 'observacion', label: 'Observación'),
      ],
    ),
    const FieldDefinition(
      key: 'evolucion',
      label: 'Evolución',
      sectionKey: 'a',
      order: 8,
      type: FieldType.multiline,
    ),
    if (includeExtraField)
      const FieldDefinition(
        key: 'alergias',
        label: 'Alergias conocidas',
        sectionKey: 's',
        order: 9,
        type: FieldType.text,
      ),
  ];

  return Template(
    id: tplId,
    slug: 'soap',
    origin: TemplateOrigin.seed,
    currentVersion: 1,
    createdAt: created,
    updatedAt: created,
    versions: [
      TemplateVersion(
        id: '01950f3a-0000-7000-8000-000000000101',
        templateId: tplId,
        slug: 'soap',
        version: 1,
        title: title,
        description: 'Formato SOAP',
        sections: const [
          SectionDefinition(key: 's', title: 'Subjetivo', order: 1),
          SectionDefinition(key: 'o', title: 'Objetivo', order: 2),
          SectionDefinition(key: 'a', title: 'Análisis', order: 3),
          SectionDefinition(key: 'p', title: 'Plan', order: 4),
        ],
        fields: fields,
        createdAt: created,
      ),
    ],
  );
}

CalculatorDefinition _buildUserCalculator({
  String id = 'user_pam_custom',
  String title = 'PAM Personalizada',
}) {
  return CalculatorDefinition(
    id: id,
    origin: CalculatorOrigin.user,
    title: title,
    category: 'cardiovascular',
    description: 'Presión arterial media',
    inputs: const [
      CalculatorInput(
        key: 'pas',
        label: 'PAS',
        type: CalculatorInputType.number,
        canonicalUnit: 'mmHg',
      ),
      CalculatorInput(
        key: 'pad',
        label: 'PAD',
        type: CalculatorInputType.number,
        canonicalUnit: 'mmHg',
      ),
    ],
    outputs: const [
      CalculatorOutput(
        key: 'pam',
        label: 'PAM',
        expression: '(pas + 2 * pad) / 3',
        unit: 'mmHg',
        primary: true,
      ),
    ],
  );
}

bool _containsUtf8(Uint8List haystack, String needle) {
  final pattern = utf8.encode(needle);
  if (pattern.isEmpty || pattern.length > haystack.length) return false;
  for (var i = 0; i <= haystack.length - pattern.length; i++) {
    var matched = true;
    for (var j = 0; j < pattern.length; j++) {
      if (haystack[i + j] != pattern[j]) {
        matched = false;
        break;
      }
    }
    if (matched) return true;
  }
  return false;
}

void main() {
  late Directory tempDir;

  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('mednexo_storage15b_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('DriftTemplateStore + TemplateRegistry persiste plantillas, CoW y seed upgrades tras reinicio',
      () async {
    final dbFile = File(p.join(tempDir.path, 'templates.db'));
    final seedV1 = _buildSeedSoapTemplate();

    final db1 = await MedNexoDatabase.openFile(dbFile, dekHex: _testDek);
    final tplStore1 = DriftTemplateStore(db1);
    final noteRepo1 = DriftNoteRepository(db1);

    final registry1 = TemplateRegistry(
      officialSource: _MemoryOfficialTemplateSource([seedV1]),
      userStore: tplStore1,
    );
    await registry1.loadAll();
    await tplStore1.syncSeedTemplates(registry1.seeds);

    // 1. Duplicar plantilla semilla como personalizada del usuario.
    final userTplId = UuidV7.generate();
    final userTpl = await registry1.duplicateAsUserTemplate(
      sourceTemplateId: seedV1.id,
      newTemplateId: userTplId,
      newVersionId: UuidV7.generate(),
      newTitle: 'Mi SOAP Cardiología',
    );
    expect(userTpl.origin, TemplateOrigin.user);
    expect(await tplStore1.hasAssociatedNotes(userTpl.id), isFalse);

    // 2. Guardar una nota vinculada a la versión 1 de la plantilla de usuario.
    final now = DateTime.utc(2026, 2, 10, 12, 0);
    await noteRepo1.saveNote(
      Note(
        id: UuidV7.generate(),
        templateId: userTpl.id,
        templateVersion: 1,
        title: 'Control Cardiología Cama 4',
        status: NoteStatus.finalized,
        values: const [
          NoteFieldValue(
            fieldKey: 'motivo_consulta',
            fieldType: FieldType.text,
            value: 'Palpitaciones intermitentes',
          ),
        ],
        createdAt: now,
        updatedAt: now,
      ),
    );
    expect(await tplStore1.hasAssociatedNotes(userTpl.id), isTrue);

    // 3. No se permite borrar plantilla con notas asociadas.
    await expectLater(
      () => tplStore1.deleteUserTemplate(userTpl.id),
      throwsA(isA<StorageException>()),
    );

    // 4. Edición estructural con notas asociadas aplica Copy-on-Write (v1 -> v2).
    final editedDraft = userTpl.activeVersion!.copyWith(
      fields: [
        ...userTpl.activeVersion!.fields,
        const FieldDefinition(
          key: 'frecuencia_cardiaca',
          label: 'Frecuencia cardíaca',
          sectionKey: 'o',
          order: 9,
          type: FieldType.number,
          unit: 'lpm',
        ),
      ],
    );
    final editOutcome = await registry1.applyEdit(
      templateId: userTpl.id,
      editedDraft: editedDraft,
      hasAssociatedNotes: await tplStore1.hasAssociatedNotes(userTpl.id),
      newVersionId: UuidV7.generate(),
    );
    expect(editOutcome.createdNewVersion, isTrue);
    expect(editOutcome.template.currentVersion, 2);

    // 5. También crear una plantilla de usuario sin notas y eliminarla limpiamente.
    final disposableId = UuidV7.generate();
    await registry1.duplicateAsUserTemplate(
      sourceTemplateId: seedV1.id,
      newTemplateId: disposableId,
      newVersionId: UuidV7.generate(),
      newTitle: 'Borrador temporal',
    );
    expect(await registry1.removeUserTemplate(disposableId), isTrue);

    await db1.checkpointWal();
    await db1.close();

    // 6. Reinicio con una nueva semilla actualizada (añade campo `alergias`).
    final db2 = await MedNexoDatabase.openFile(dbFile, dekHex: _testDek);
    try {
      final tplStore2 = DriftTemplateStore(db2);
      final seedUpdated = _buildSeedSoapTemplate(includeExtraField: true);
      final synced = await tplStore2.syncSeedTemplates([seedUpdated]);
      expect(synced.single.currentVersion, 2);
      expect(synced.single.versions, hasLength(2));

      // La versión histórica v1 sigue accesible e intacta.
      final seedV1FromDb = await tplStore2.getTemplateVersion(seedV1.id, 1);
      expect(seedV1FromDb, isNotNull);
      expect(seedV1FromDb!.fieldByKey('alergias'), isNull);

      final seedV2FromDb = await tplStore2.getTemplateVersion(seedV1.id, 2);
      expect(seedV2FromDb, isNotNull);
      expect(seedV2FromDb!.fieldByKey('alergias'), isNotNull);

      // La plantilla personalizada del usuario sobrevivió con v1 y v2.
      final registry2 = TemplateRegistry(
        officialSource: _MemoryOfficialTemplateSource([seedUpdated]),
        userStore: tplStore2,
      );
      await registry2.loadAll();
      final restoredUser = registry2.byId(userTpl.id);
      expect(restoredUser, isNotNull);
      expect(restoredUser!.currentVersion, 2);
      expect(restoredUser.versions, hasLength(2));
      expect(registry2.byId(disposableId), isNull);
    } finally {
      await db2.close();
    }
  });

  test('DriftCalculatorStore + CalculatorRegistry persiste calculadoras cifradas tras reinicio',
      () async {
    final dbFile = File(p.join(tempDir.path, 'calculators.db'));
    final userCalc = _buildUserCalculator();

    final db1 = await MedNexoDatabase.openFile(dbFile, dekHex: _testDek);
    final calcStore1 = DriftCalculatorStore(db1);
    final reg1 = CalculatorRegistry(
      officialSource: const _MemoryOfficialCalculatorSource([]),
      userStore: calcStore1,
    );
    await reg1.loadAll();
    await reg1.registerUserCalculator(userCalc);
    await db1.checkpointWal();
    await db1.close();

    // Verifica que no haya texto plano de la calculadora en disco.
    final rawBytes = await dbFile.readAsBytes();
    expect(_containsUtf8(rawBytes, 'PAM Personalizada'), isFalse);
    expect(_containsUtf8(rawBytes, 'user_pam_custom'), isFalse);

    final db2 = await MedNexoDatabase.openFile(dbFile, dekHex: _testDek);
    try {
      final calcStore2 = DriftCalculatorStore(db2);
      final reg2 = CalculatorRegistry(
        officialSource: const _MemoryOfficialCalculatorSource([]),
        userStore: calcStore2,
      );
      await reg2.loadAll();

      final restored = reg2.byId('user_pam_custom');
      expect(restored, isNotNull);
      expect(restored!.title, 'PAM Personalizada');
      expect(restored.origin, CalculatorOrigin.user);

      expect(await reg2.removeUserCalculator('user_pam_custom'), isTrue);
      expect(await calcStore2.loadUserCalculators(), isEmpty);
    } finally {
      await db2.close();
    }
  });

  test('DriftNoteRepository soporta todos los FieldType, búsqueda FTS5 sin tildes y borrado',
      () async {
    final dbFile = File(p.join(tempDir.path, 'notes_repo.db'));
    final db = await MedNexoDatabase.openFile(dbFile, dekHex: _testDek);
    try {
      final tplStore = DriftTemplateStore(db);
      final noteRepo = DriftNoteRepository(db);
      final seed = _buildSeedSoapTemplate();
      await tplStore.syncSeedTemplates([seed]);

      final noteId1 = UuidV7.generate();
      final noteId2 = UuidV7.generate();
      final t1 = DateTime.utc(2026, 3, 1, 10, 0);
      final t2 = DateTime.utc(2026, 3, 2, 10, 0);

      final note1 = Note(
        id: noteId1,
        templateId: seed.id,
        templateVersion: 1,
        title: 'Evaluación hipertensión crónica',
        status: NoteStatus.finalized,
        values: const [
          NoteFieldValue(
            fieldKey: 'motivo_consulta',
            fieldType: FieldType.text,
            value: 'Cefalea holocraneana persistente',
            source: NoteValueSource.asr,
          ),
          NoteFieldValue(
            fieldKey: 'ta_sistolica',
            fieldType: FieldType.number,
            value: 165,
            source: NoteValueSource.ocr,
          ),
          NoteFieldValue(
            fieldKey: 'fiebre',
            fieldType: FieldType.boolean,
            value: false,
          ),
          NoteFieldValue(
            fieldKey: 'sintomas',
            fieldType: FieldType.multiselect,
            value: ['cefalea', 'disnea'],
          ),
          NoteFieldValue(
            fieldKey: 'fecha_inicio',
            fieldType: FieldType.date,
            value: '2026-02-28',
          ),
          NoteFieldValue(
            fieldKey: 'hora_registro',
            fieldType: FieldType.datetime,
            value: '2026-03-01T10:00:00Z',
          ),
          NoteFieldValue(
            fieldKey: 'conducta',
            fieldType: FieldType.select,
            value: 'observacion',
          ),
          NoteFieldValue(
            fieldKey: 'evolucion',
            fieldType: FieldType.multiline,
            value: 'Se indica ajuste antihipertensivo y control seriado.',
            source: NoteValueSource.pdfImport,
          ),
        ],
        createdAt: t1,
        updatedAt: t1,
      );

      final note2 = Note(
        id: noteId2,
        templateId: seed.id,
        templateVersion: 1,
        title: 'Control respiratorio estable',
        status: NoteStatus.draft,
        values: const [
          NoteFieldValue(
            fieldKey: 'motivo_consulta',
            fieldType: FieldType.text,
            value: 'Tos seca leve sin fiebre',
          ),
        ],
        createdAt: t2,
        updatedAt: t2,
      );

      await noteRepo.saveNote(note1);
      await noteRepo.saveNote(note2);

      // Listado ordenado por updated_at DESC.
      final listed = await noteRepo.listNotes();
      expect(listed.map((n) => n.id).toList(), [noteId2, noteId1]);

      // Round-trip de tipos de campo.
      final fetched = await noteRepo.getNoteById(noteId1);
      expect(fetched, isNotNull);
      expect(fetched!.valueByKey('ta_sistolica')?.value, 165);
      expect(fetched.valueByKey('fiebre')?.value, false);
      expect(fetched.valueByKey('sintomas')?.value, ['cefalea', 'disnea']);
      expect(fetched.valueByKey('motivo_consulta')?.source, NoteValueSource.asr);
      expect(fetched.valueByKey('evolucion')?.source, NoteValueSource.pdfImport);

      // Búsqueda FTS5 sin tildes y con puntuación arbitraria (sanitizada).
      final hitsAccent = await noteRepo.searchNotes('hipertension');
      expect(hitsAccent.map((n) => n.id).toList(), [noteId1]);

      final hitsBody = await noteRepo.searchNotes('holocraneana "165" -foo:');
      expect(hitsBody, isEmpty); // "foo" no existe en la nota, pero no lanza error FTS5.

      final hitsPrefix = await noteRepo.searchNotes('antihipertens');
      expect(hitsPrefix.map((n) => n.id).toList(), [noteId1]);

      // Soft-delete retira la nota del listado activo y del índice FTS5.
      expect(await noteRepo.softDeleteNote(noteId1), isTrue);
      expect(await noteRepo.countNotes(), 1);
      expect(await noteRepo.countNotes(includeDeleted: true), 2);
      expect(await noteRepo.searchNotes('hipertension'), isEmpty);

      // Hard-delete elimina definitivamente.
      expect(await noteRepo.hardDeleteNote(noteId1), isTrue);
      expect(await noteRepo.getNoteById(noteId1, includeDeleted: true), isNull);
    } finally {
      await db.close();
    }
  });

  test('LocalStorageController maneja ciclo de vida, fallo de Keystore sin borrado y crypto-shredding',
      () async {
    final secureStore = InMemorySecureKeyValueStore();
    final seed = _buildSeedSoapTemplate();

    final controller1 = LocalStorageController(
      directoryProvider: () async => tempDir,
      secureStore: secureStore,
      officialTemplateSource: _MemoryOfficialTemplateSource([seed]),
      officialCalculatorSource: const _MemoryOfficialCalculatorSource([]),
    );
    await controller1.initialize();

    expect(controller1.isReady, isTrue);
    expect(controller1.databaseFile!.existsSync(), isTrue);
    expect(controller1.templateRegistry!.bySlug('soap'), isNotNull);

    // Guarda una nota y cierra limpiamente.
    final noteId = UuidV7.generate();
    final now = DateTime.utc(2026, 3, 5);
    await controller1.noteRepository!.saveNote(
      Note(
        id: noteId,
        templateId: seed.id,
        templateVersion: 1,
        title: 'Nota persistente cifrada',
        status: NoteStatus.finalized,
        values: const [
          NoteFieldValue(
            fieldKey: 'motivo_consulta',
            fieldType: FieldType.text,
            value: 'Dato clínico confidencial',
          ),
        ],
        createdAt: now,
        updatedAt: now,
      ),
    );
    await controller1.close();

    // Simula pérdida de la DEK en Keystore con la BD aún existente en disco.
    final lostKeyStore = InMemorySecureKeyValueStore();
    final brokenController = LocalStorageController(
      directoryProvider: () async => tempDir,
      secureStore: lostKeyStore,
      officialTemplateSource: _MemoryOfficialTemplateSource([seed]),
      officialCalculatorSource: const _MemoryOfficialCalculatorSource([]),
    );
    await brokenController.initialize();

    expect(brokenController.hasDecryptionError, isTrue);
    expect(
      brokenController.decryptionError?.reason,
      DecryptionFailureReason.missingKeyForExistingDatabase,
    );
    // El archivo cifrado en disco NO fue borrado ni sobrescrito.
    expect(controller1.databaseFile!.existsSync(), isTrue);

    // Reapertura con el Keystore original recupera la nota íntegra.
    final controller2 = LocalStorageController(
      directoryProvider: () async => tempDir,
      secureStore: secureStore,
      officialTemplateSource: _MemoryOfficialTemplateSource([seed]),
      officialCalculatorSource: const _MemoryOfficialCalculatorSource([]),
    );
    await controller2.initialize();
    expect(controller2.isReady, isTrue);
    final restored = await controller2.noteRepository!.getNoteById(noteId);
    expect(restored?.title, 'Nota persistente cifrada');

    // Crypto-shredding borra .db, -wal, -shm y la DEK del Keystore.
    await controller2.wipeAllLocalData(reinitialize: false);
    expect(controller2.databaseFile!.existsSync(), isFalse);
    expect(File('${controller2.databaseFile!.path}-wal').existsSync(), isFalse);
    expect(File('${controller2.databaseFile!.path}-shm').existsSync(), isFalse);
    expect(await secureStore.read(DekManager.defaultStorageKey), isNull);

    controller1.dispose();
    brokenController.dispose();
    controller2.dispose();
  });

  testWidgets('RootGate muestra StorageRecoveryScreen cuando falla el descifrado',
      (tester) async {
    final dbFile = File(
      p.join(tempDir.path, LocalStorageController.defaultDatabaseFileName),
    );
    dbFile.writeAsBytesSync(const [1, 2, 3, 4, 5, 6, 7, 8]);

    final brokenStorage = LocalStorageController(
      directoryProvider: () async => tempDir,
      secureStore: InMemorySecureKeyValueStore(),
      officialTemplateSource: const _MemoryOfficialTemplateSource([]),
      officialCalculatorSource: const _MemoryOfficialCalculatorSource([]),
    );
    await tester.runAsync(() => brokenStorage.initialize());
    expect(brokenStorage.hasDecryptionError, isTrue);

    final session = Session(
      initialUser: const User(id: 'u1', email: 'medico@mednexo.local'),
      secureStore: InMemorySecureKeyValueStore(),
    );
    final aiSettings = AiSettings();
    final navigation = NavigationState();
    addTearDown(() {
      session.dispose();
      aiSettings.dispose();
      navigation.dispose();
      brokenStorage.dispose();
    });

    await tester.pumpWidget(
      MedNexoApp(
        session: session,
        aiSettings: aiSettings,
        navigation: navigation,
        storage: brokenStorage,
      ),
    );

    expect(find.text('No se pudo abrir la base de datos cifrada'), findsOneWidget);
    expect(find.text('Reintentar apertura'), findsOneWidget);
    expect(find.text('Reiniciar base local limpia'), findsOneWidget);
    expect(dbFile.existsSync(), isTrue);

    // Abrir diálogo de confirmación y cancelar preserva el archivo.
    await tester.tap(find.text('Reiniciar base local limpia'));
    await tester.pumpAndSettle();
    expect(find.text('¿Reiniciar base de datos local?'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(dbFile.existsSync(), isTrue);
  });
}
