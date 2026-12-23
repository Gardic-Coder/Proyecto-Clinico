import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/calculators/models/calculator_definition.dart';
import 'package:mednexo/calculators/registry/asset_calculator_source.dart';
import 'package:mednexo/patients/models/encounter.dart';
import 'package:mednexo/patients/models/patient.dart';
import 'package:mednexo/platform/secure/keystore_secure_store.dart';
import 'package:mednexo/security/zk_kdf.dart';
import 'package:mednexo/storage/local_backup_service.dart';
import 'package:mednexo/storage/local_storage_controller.dart';
import 'package:mednexo/templates/models/field_type.dart';
import 'package:mednexo/templates/models/note_fragment.dart';
import 'package:mednexo/templates/models/note_models.dart';
import 'package:mednexo/templates/registry/asset_template_source.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Parámetros Argon2id rápidos dentro del rango validado por ZkKdfParameters
  // (32 MiB, t=2) para pruebas de corrupción/versión; el round-trip principal
  // usa Argon2id v1 de producción (64 MiB, t=3).
  const fastTestKdf = ZkKdfParameters(
    algorithm: ZkKdfAlgorithm.argon2id,
    version: 1,
    memoryKiB: 32 * 1024,
    iterations: 2,
    parallelism: 1,
    hashLength: 32,
    saltLength: 16,
  );

  group('LocalBackupService & MnxBackupCodec (#39)', () {
    late Directory root;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('mednexo_mnx_backup_');
    });

    tearDown(() async {
      if (await root.exists()) {
        await root.delete(recursive: true);
      }
    });

    Future<LocalStorageController> openFreshDevice(String name) async {
      final dir = await Directory(p.join(root.path, name)).create();
      final controller = LocalStorageController(
        directoryProvider: () async => dir,
        documentsDirectoryProvider: () async => dir,
        cacheDirectoryProvider: () async => dir,
        secureStore: InMemorySecureKeyValueStore(),
        officialTemplateSource: AssetTemplateSource(),
        officialCalculatorSource: _EmptyCalculatorSource(),
      );
      await controller.initialize();
      expect(controller.isReady, isTrue, reason: controller.errorMessage);
      return controller;
    }

    test(
        'exporta backup .mnx v2 con Argon2id+AES-256-GCM y lo restaura íntegro en otro dispositivo',
        () async {
      final deviceA = await openFreshDevice('device_a');
      addTearDown(deviceA.dispose);
      final deviceB = await openFreshDevice('device_b');
      addTearDown(deviceB.dispose);

      final now = DateTime.utc(2026, 12, 23, 12, 0);
      final patient = Patient(
        id: '01950f3a-0000-7000-8000-000000000101',
        displayName: 'Paciente Sintetico Alpha',
        documentType: PatientDocumentType.cedula,
        documentNumber: 'V-99000111',
        createdAt: now,
        updatedAt: now,
      );
      await deviceA.patientRepository!.savePatient(patient);

      final encounter = Encounter(
        id: '01950f3a-0000-7000-8000-000000000201',
        patientId: patient.id,
        occurredAt: now,
        type: EncounterType.outpatient,
        reason: 'Control hipertensión',
        createdAt: now,
        updatedAt: now,
      );
      await deviceA.encounterRepository!.saveEncounter(encounter);

      final tpl = deviceA.templateRegistry!.all().first;
      final note = Note(
        id: '01950f3a-0000-7000-8000-000000000301',
        patientId: patient.id,
        encounterId: encounter.id,
        templateId: tpl.id,
        templateVersion: tpl.currentVersion,
        title: 'Evolución cardiología sintética',
        status: NoteStatus.finalized,
        values: const [
          NoteFieldValue(
            fieldKey: 'subjetivo',
            fieldType: FieldType.multiline,
            value: 'Cefalea frontal leve sin disnea',
          ),
        ],
        createdAt: now,
        updatedAt: now,
      );
      final fragments = [
        NoteFragment(
          id: '01950f3a-0000-7000-8000-000000000401',
          noteId: note.id,
          text: 'Cefalea frontal leve sin disnea',
          fieldKey: 'subjetivo',
          orderIndex: 0,
          createdAt: now,
          updatedAt: now,
        ),
      ];
      await deviceA.noteRepository!.saveNoteWithFragments(note, fragments);

      final service = LocalBackupService();
      final backupFile = File(p.join(root.path, 'respaldo.mnx'));
      await service.exportToFile(
        db: deviceA.database!,
        destination: backupFile,
        passphrase: 'ClaveSegura-2026!',
        keyVersion: 1,
      );

      // El archivo cifrado no contiene texto plano clínico ni recovery phrase
      final rawText = await backupFile.readAsString();
      expect(rawText, isNot(contains('Paciente Sintetico Alpha')));
      expect(rawText, isNot(contains('Cefalea frontal')));
      expect(rawText, isNot(contains('recovery_phrase')));
      expect(rawText, isNot(contains('embeddings')));

      // Restaurar en un segundo dispositivo con otra DEK
      final summary = await service.restoreFromFile(
        db: deviceB.database!,
        source: backupFile,
        passphrase: 'ClaveSegura-2026!',
      );

      expect(summary.migratedFromV1, isFalse);
      expect(summary.keyVersion, 1);
      expect(summary.patientsCount, greaterThanOrEqualTo(1));
      expect(summary.encountersCount, 1);
      expect(summary.notesCount, 1);
      expect(summary.fragmentsCount, 1);

      final restoredPatient =
          await deviceB.patientRepository!.getPatientById(patient.id);
      expect(restoredPatient?.displayName, 'Paciente Sintetico Alpha');

      final restoredNote =
          await deviceB.noteRepository!.getNoteWithFragments(note.id);
      expect(restoredNote, isNotNull);
      expect(restoredNote!.note.title, 'Evolución cardiología sintética');
      expect(restoredNote.fragments, hasLength(1));

      // Búsqueda FTS5 reconstruida en el nuevo dispositivo
      final searchHits = await deviceB.noteRepository!.searchNotes('Cefalea');
      expect(searchHits.map((n) => n.id), contains(note.id));
    });

    test('migra automáticamente un backup v1 legacy al restaurar en v2',
        () async {
      final device = await openFreshDevice('device_v1');
      addTearDown(device.dispose);

      final tpl = device.templateRegistry!.all().first;
      final nowIso = DateTime.utc(2026, 12, 1).toIso8601String();
      final legacyV1Payload = MnxBackupPayload(
        contractVersion: 1,
        exportedAt: DateTime.utc(2026, 12, 1),
        patients: const [],
        encounters: const [],
        templates: const [],
        templateVersions: const [],
        notes: [
          {
            'id': '01950f3a-0000-7000-8000-000000000901',
            'template_id': tpl.id,
            'template_version': tpl.currentVersion,
            'contract_version': 1,
            'title': 'Nota legacy v1',
            'status': 'finalized',
            'created_at': nowIso,
            'updated_at': nowIso,
            'deleted_at': null,
          },
        ],
        noteFieldValues: [
          {
            'note_id': '01950f3a-0000-7000-8000-000000000901',
            'field_key': 'subjetivo',
            'field_type': 'multiline',
            'value_json': '"Dolor abdominal"',
            'searchable_text': 'Dolor abdominal',
            'source': 'manual',
          },
        ],
        noteFragments: const [],
        userCalculators: const [],
      );

      final codec = MnxBackupCodec(defaultKdf: fastTestKdf);
      final bytes = await codec.encode(
        payload: legacyV1Payload,
        passphrase: 'ClaveLegacy-1234',
      );

      final service = LocalBackupService(codec: codec);
      final summary = await service.restoreFromBytes(
        db: device.database!,
        bytes: bytes,
        passphrase: 'ClaveLegacy-1234',
      );

      expect(summary.migratedFromV1, isTrue);
      expect(summary.notesCount, 1);
      expect(summary.fragmentsCount, 1);

      final restored = await device.noteRepository!
          .getNoteWithFragments('01950f3a-0000-7000-8000-000000000901');
      expect(restored, isNotNull);
      expect(restored!.note.patientId, kPlaceholderPatientId);
      expect(restored.fragments.first.text, 'Dolor abdominal');
    });

    test('rechaza contraseña incorrecta, ciphertext corrupto y versión incompatible',
        () async {
      final codec = MnxBackupCodec(defaultKdf: fastTestKdf);
      final payload = MnxBackupPayload(
        contractVersion: 2,
        exportedAt: DateTime.utc(2026, 12, 23),
        patients: const [],
        encounters: const [],
        templates: const [],
        templateVersions: const [],
        notes: const [],
        noteFieldValues: const [],
        noteFragments: const [],
        userCalculators: const [],
      );

      final bytes = await codec.encode(
        payload: payload,
        passphrase: 'Correcta-2026',
      );

      // 1. Contraseña incorrecta
      await expectLater(
        codec.decode(bytes: bytes, passphrase: 'Incorrecta-2026'),
        throwsA(isA<MnxBackupDecryptionException>()),
      );

      // 2. Corrupción en ciphertext
      final map = Map<String, dynamic>.from(
        jsonDecode(utf8.decode(bytes)) as Map,
      );
      final ct = base64Decode(map['ciphertext'] as String);
      ct[0] ^= 0xff;
      map['ciphertext'] = base64Encode(ct);
      final tampered = Uint8List.fromList(utf8.encode(jsonEncode(map)));
      await expectLater(
        codec.decode(bytes: tampered, passphrase: 'Correcta-2026'),
        throwsA(isA<MnxBackupDecryptionException>()),
      );

      // 3. Versión incompatible
      final futureMap = Map<String, dynamic>.from(
        jsonDecode(utf8.decode(bytes)) as Map,
      )..['contract_version'] = 99;
      final futureBytes =
          Uint8List.fromList(utf8.encode(jsonEncode(futureMap)));
      await expectLater(
        codec.decode(bytes: futureBytes, passphrase: 'Correcta-2026'),
        throwsA(isA<MnxBackupVersionException>()),
      );

      // 4. Payload prohibido con recovery_phrase
      expect(
        () => MnxBackupPayload.fromJson({
          'contract_version': 2,
          'recovery_phrase': 'nunca incluir',
        }),
        throwsA(isA<MnxBackupFormatException>()),
      );
    });
  });
}

class _EmptyCalculatorSource implements OfficialCalculatorSource {
  @override
  Future<List<CalculatorDefinition>> loadOfficialCalculators() async =>
      const <CalculatorDefinition>[];
}
