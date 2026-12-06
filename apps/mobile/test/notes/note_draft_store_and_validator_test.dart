import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/calculators/registry/asset_calculator_source.dart';
import 'package:mednexo/features/notes/note_editor_validator.dart';
import 'package:mednexo/storage/storage.dart';
import 'package:mednexo/templates/models/field_definition.dart';
import 'package:mednexo/templates/models/field_type.dart';
import 'package:mednexo/templates/models/note_models.dart';
import 'package:mednexo/templates/models/template_models.dart';
import 'package:mednexo/templates/registry/asset_template_source.dart';
import 'package:path/path.dart' as p;

const _dek =
    '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

class _DiskSoapSource implements OfficialTemplateSource {
  @override
  Future<List<Template>> loadSeedTemplates() async {
    final raw = File('assets/templates/soap.json').readAsStringSync();
    return [Template.fromJsonString(raw)];
  }
}

bool _containsUtf8(Uint8List bytes, String needle) {
  final pattern = utf8.encode(needle);
  if (pattern.isEmpty || pattern.length > bytes.length) return false;
  for (var i = 0; i <= bytes.length - pattern.length; i++) {
    var ok = true;
    for (var j = 0; j < pattern.length; j++) {
      if (bytes[i + j] != pattern[j]) {
        ok = false;
        break;
      }
    }
    if (ok) return true;
  }
  return false;
}

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('Migración producción v1 -> v2 y DriftNoteDraftStore (slot único cifrado)', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('mednexo_draft_v2_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('migra una BD v1 real a v3 preservando notas y creando note_autosave_draft',
        () async {
      final dbFile = File(p.join(tempDir.path, 'prod_v1_to_v3.db'));

      // 1. Crear BD en v1 y sembrar con SQL v1 (los repositorios actuales son v3).
      final dbV1 = await MedNexoDatabase.openFile(
        dbFile,
        dekHex: _dek,
        schemaVersion: 1,
      );
      final soap = (await _DiskSoapSource().loadSeedTemplates()).single;
      final version = soap.activeVersion!;
      final now = DateTime.utc(2026, 12, 4, 10, 0);
      final ts = now.toIso8601String();

      await dbV1.customStatement(
        '''
        INSERT INTO templates (id, slug, origin, current_version, created_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?)
        ''',
        [soap.id, soap.slug, 'seed', 1, ts, ts],
      );
      await dbV1.customStatement(
        '''
        INSERT INTO template_versions
          (id, template_id, version, contract_version, slug, language, title,
           description, sections_json, fields_json, created_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ''',
        [
          version.id,
          soap.id,
          version.version,
          version.contractVersion,
          soap.slug,
          version.language,
          version.title,
          version.description,
          jsonEncode(version.sections.map((s) => s.toJson()).toList()),
          jsonEncode(version.fields.map((f) => f.toJson()).toList()),
          ts,
        ],
      );
      await dbV1.customStatement(
        '''
        INSERT INTO notes
          (id, template_id, template_version, contract_version, title, status,
           created_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ''',
        [
          'note-original-1',
          soap.id,
          version.version,
          1,
          'Paciente previo v1',
          'finalized',
          ts,
          ts,
        ],
      );
      await dbV1.customStatement(
        '''
        INSERT INTO note_field_values
          (note_id, field_key, field_type, value_json, searchable_text, source)
        VALUES (?, ?, ?, ?, ?, ?)
        ''',
        [
          'note-original-1',
          'subjetivo',
          'multiline',
          jsonEncode('Dolor torácico atípico'),
          'Dolor torácico atípico',
          'manual',
        ],
      );
      await dbV1.customStatement(
        'INSERT INTO notes_fts (note_id, title, body) VALUES (?, ?, ?)',
        ['note-original-1', 'Paciente previo v1', 'Dolor torácico atípico'],
      );
      await dbV1.checkpointWal();
      await dbV1.close();

      // 2. Reabrir con esquema de producción actual (v3).
      final dbV3 = await MedNexoDatabase.openFile(dbFile, dekHex: _dek);
      try {
        final settings = await dbV3.inspectCipherSettings();
        expect(settings['user_version'], '3');

        final migratedNote =
            await DriftNoteRepository(dbV3).getNoteById('note-original-1');
        expect(migratedNote, isNotNull);
        expect(migratedNote!.title, 'Paciente previo v1');
        expect(
          migratedNote.patientId,
          '01950f3a-0000-7000-8000-0000000000ff',
        );

        final draftStore = DriftNoteDraftStore(dbV3);
        expect(await draftStore.hasDraft(), isFalse);

        // El constraint CHECK (id = 1) impide crear un segundo slot.
        await expectLater(
          () => dbV3.customStatement(
            '''
            INSERT INTO note_autosave_draft (
              id, source_note_id, patient_id, template_id, template_version,
              contract_version, title, status, values_json, updated_at
            ) VALUES (2, NULL, ?, ?, ?, 2, 'Otro', 'draft', '[]', ?)
            ''',
            [
              '01950f3a-0000-7000-8000-0000000000ff',
              soap.id,
              version.version,
              now.toIso8601String(),
            ],
          ),
          throwsA(anything),
        );
      } finally {
        await dbV3.close();
      }
    });

    test('aisla copia temporal sin sobrescribir nota finalizada, hace commit atómico y cifra en disco',
        () async {
      final storage = LocalStorageController(
        directoryProvider: () async => tempDir,
        secureStore: InMemorySecureKeyValueStore(),
        officialTemplateSource: _DiskSoapSource(),
        officialCalculatorSource: const InMemoryOfficialCalculatorSource([]),
      );
      addTearDown(() async {
        await storage.close();
        storage.dispose();
      });

      await storage.initialize();
      final noteRepo = storage.noteRepository!;
      final draftStore = storage.noteDraftStore!;
      final soap = storage.templateRegistry!.all().single;
      final t0 = DateTime.utc(2026, 12, 4, 11, 0);

      // Nota original ya finalizada.
      final original = Note(
        id: 'note-final-1',
        templateId: soap.id,
        templateVersion: soap.activeVersion!.version,
        title: 'Nota finalizada original',
        status: NoteStatus.finalized,
        values: const [
          NoteFieldValue(
            fieldKey: 'subjetivo',
            fieldType: FieldType.multiline,
            value: 'Texto original confirmado',
          ),
        ],
        createdAt: t0,
        updatedAt: t0,
      );
      await noteRepo.saveNote(original);

      // Autoguardado de una edición sobre la copia temporal.
      await draftStore.saveDraft(
        NoteAutosaveDraft(
          sourceNoteId: original.id,
          templateId: soap.id,
          templateVersion: soap.activeVersion!.version,
          title: 'Nota editada temporalmente',
          status: NoteStatus.finalized,
          values: const [
            NoteFieldValue(
              fieldKey: 'subjetivo',
              fieldType: FieldType.multiline,
              value: 'SecretaClinicaTemporalXYZ999',
            ),
          ],
          updatedAt: t0.add(const Duration(minutes: 2)),
        ),
      );

      // La nota original sigue 100 % intacta.
      final stillOriginal = await noteRepo.getNoteById(original.id);
      expect(stillOriginal!.title, 'Nota finalizada original');
      expect(
        stillOriginal.valueByKey('subjetivo')!.value,
        'Texto original confirmado',
      );

      // El contenido de la copia temporal permanece cifrado en disco.
      await storage.database!.checkpointWal();
      final rawBytes = await storage.databaseFile!.readAsBytes();
      expect(_containsUtf8(rawBytes, 'SecretaClinicaTemporalXYZ999'), isFalse);

      // Descartar borra solo la copia temporal.
      await draftStore.clearDraft();
      expect(await draftStore.loadDraft(), isNull);
      expect((await noteRepo.getNoteById(original.id))!.title,
          'Nota finalizada original');

      // Volver a autoguardar y luego hacer commit atómico.
      await draftStore.saveDraft(
        NoteAutosaveDraft(
          sourceNoteId: original.id,
          templateId: soap.id,
          templateVersion: soap.activeVersion!.version,
          title: 'Nota finalizada actualizada',
          status: NoteStatus.finalized,
          values: const [
            NoteFieldValue(
              fieldKey: 'subjetivo',
              fieldType: FieldType.multiline,
              value: 'Texto confirmado v2',
            ),
          ],
          updatedAt: t0.add(const Duration(minutes: 5)),
        ),
      );

      await draftStore.commitNoteAndClearDraft(
        Note(
          id: original.id,
          templateId: soap.id,
          templateVersion: soap.activeVersion!.version,
          title: 'Nota finalizada actualizada',
          status: NoteStatus.finalized,
          values: const [
            NoteFieldValue(
              fieldKey: 'subjetivo',
              fieldType: FieldType.multiline,
              value: 'Texto confirmado v2',
            ),
          ],
          createdAt: original.createdAt,
          updatedAt: t0.add(const Duration(minutes: 5)),
        ),
        noteRepo,
      );

      expect(await draftStore.hasDraft(), isFalse);
      final updated = await noteRepo.getNoteById(original.id);
      expect(updated!.title, 'Nota finalizada actualizada');
      expect(updated.valueByKey('subjetivo')!.value, 'Texto confirmado v2');
    });
  });

  group('NoteEditorValidator — los 8 FieldType y reglas de validación', () {
    final version = TemplateVersion(
      id: 'ver-1',
      templateId: 'tpl-1',
      version: 1,
      title: 'Plantilla completa',
      createdAt: DateTime.utc(2026, 1, 1),
      fields: const [
        FieldDefinition(
          key: 'presion',
          label: 'Presión arterial',
          order: 1,
          type: FieldType.text,
          required: true,
          validation: FieldValidation(
            maxLength: 10,
            pattern: r'^\d{2,3}/\d{2,3}$',
          ),
        ),
        FieldDefinition(
          key: 'nota',
          label: 'Evolución',
          order: 2,
          type: FieldType.multiline,
          required: true,
        ),
        FieldDefinition(
          key: 'fc',
          label: 'Frecuencia cardíaca',
          order: 3,
          type: FieldType.number,
          required: true,
          validation: FieldValidation(min: 20, max: 260, integer: true),
        ),
        FieldDefinition(
          key: 'fecha',
          label: 'Fecha',
          order: 4,
          type: FieldType.date,
          required: true,
        ),
        FieldDefinition(
          key: 'fecha_hora',
          label: 'Fecha y hora',
          order: 5,
          type: FieldType.datetime,
          required: false,
        ),
        FieldDefinition(
          key: 'prioridad',
          label: 'Prioridad',
          order: 6,
          type: FieldType.select,
          required: true,
          options: [
            FieldOption(value: 'alta', label: 'Alta'),
            FieldOption(value: 'baja', label: 'Baja'),
          ],
        ),
        FieldDefinition(
          key: 'alergias',
          label: '¿Alergias?',
          order: 7,
          type: FieldType.boolean,
        ),
        FieldDefinition(
          key: 'sintomas',
          label: 'Síntomas',
          order: 8,
          type: FieldType.multiselect,
          required: true,
          options: [
            FieldOption(value: 'fiebre', label: 'Fiebre'),
            FieldOption(value: 'tos', label: 'Tos'),
          ],
        ),
      ],
    );

    test('valida pattern RegExp, maxLength, integer, min/max y required al finalizar', () {
      // En borrador (enforceRequired=false), campos vacíos pasan pero formatos inválidos fallan.
      final draftErrors = NoteEditorValidator.validateAll(
        version,
        title: 'Control guardia',
        values: {'presion': 'abc', 'fc': null},
        rawTexts: {'presion': 'abc', 'fc': '72.5'},
        enforceRequired: false,
      );
      expect(draftErrors.containsKey('presion'), isTrue);
      expect(draftErrors['fc'], 'Debe ser un número entero');
      expect(draftErrors.containsKey('nota'), isFalse);

      // Al finalizar (enforceRequired=true), exige todos los obligatorios.
      final finalizeErrors = NoteEditorValidator.validateAll(
        version,
        title: '',
        values: const {},
        enforceRequired: true,
      );
      expect(finalizeErrors.containsKey(NoteEditorValidator.titleErrorKey), isTrue);
      expect(finalizeErrors.containsKey('presion'), isTrue);
      expect(finalizeErrors.containsKey('nota'), isTrue);
      expect(finalizeErrors.containsKey('fc'), isTrue);
      expect(finalizeErrors.containsKey('fecha'), isTrue);
      expect(finalizeErrors.containsKey('prioridad'), isTrue);
      expect(finalizeErrors.containsKey('sintomas'), isTrue);
      expect(finalizeErrors.containsKey('fecha_hora'), isFalse);
      expect(finalizeErrors.containsKey('alergias'), isFalse);

      // Caso 100 % válido.
      final validValues = <String, Object?>{
        'presion': '120/80',
        'nota': 'Paciente estable',
        'fc': 72,
        'fecha': '2026-12-04',
        'fecha_hora': '2026-12-04T10:30:00.000',
        'prioridad': 'alta',
        'alergias': false,
        'sintomas': ['fiebre'],
      };
      final validRaw = {'presion': '120/80', 'nota': 'Paciente estable', 'fc': '72'};
      expect(
        NoteEditorValidator.validateAll(
          version,
          title: 'Control guardia',
          values: validValues,
          rawTexts: validRaw,
          enforceRequired: true,
        ),
        isEmpty,
      );

      final progress = NoteEditorValidator.countRequiredProgress(
        version,
        validValues,
        rawTexts: validRaw,
      );
      expect(progress.total, 6);
      expect(progress.filled, 6);
      expect(progress.isComplete, isTrue);
    });
  });
}
