import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/templates/models/field_definition.dart';
import 'package:mednexo/templates/models/field_type.dart';
import 'package:mednexo/templates/models/note_models.dart';
import 'package:mednexo/templates/models/section_definition.dart';
import 'package:mednexo/templates/models/template_models.dart';
import 'package:mednexo/templates/validation/template_validator.dart';

void main() {
  const templateValidator = TemplateValidator();
  const noteValidator = NoteValidator();

  group('Compatibilidad real con packages/contracts/fixtures/dev-seed.json', () {
    test('parsea, valida y hace round-trip exacto de plantillas y notas semilla', () {
      final seedFile = File('../../packages/contracts/fixtures/dev-seed.json');
      expect(seedFile.existsSync(), isTrue);

      final decoded = jsonDecode(seedFile.readAsStringSync()) as Map<String, dynamic>;
      final templatesRaw = decoded['templates'] as List<dynamic>;
      final notesRaw = decoded['notes'] as List<dynamic>;

      final templates = templatesRaw
          .map((e) => Template.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      final notes = notesRaw
          .map((e) => Note.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();

      expect(templates.length, 2);
      expect(notes.length, 2);

      for (final template in templates) {
        expect(templateValidator.validateTemplate(template), isEmpty);
        final roundTrip = Template.fromJsonString(template.toJsonString());
        expect(roundTrip.id, template.id);
        expect(roundTrip.slug, template.slug);
        expect(roundTrip.activeVersion!.fields.length, template.activeVersion!.fields.length);
      }

      // Valida cada nota sintética contra su TemplateVersion exacta.
      final byId = {for (final t in templates) t.id: t};
      for (final note in notes) {
        final version = byId[note.templateId]!.versionByNumber(note.templateVersion)!;
        expect(noteValidator.validateNote(note, version), isEmpty);

        final roundTrip = Note.fromJsonString(note.toJsonString());
        expect(roundTrip.id, note.id);
        expect(roundTrip.values.length, note.values.length);
      }
    });
  });

  group('TemplateValidator — los 8 tipos, metadatos ML-ready y casos inválidos', () {
    TemplateVersion buildCompleteVersion() => TemplateVersion(
          id: 'ver-1',
          templateId: 'tpl-1',
          version: 1,
          slug: 'ingreso_demo',
          title: 'Nota de Ingreso Demo',
          description: 'Plantilla completa con los 8 tipos del Contrato v1.',
          createdAt: DateTime.utc(2026, 1, 1),
          sections: const [
            SectionDefinition(
              key: 'identificacion',
              title: 'Identificación',
              order: 1,
              style: SectionStyle.table,
            ),
            SectionDefinition(
              key: 'clinica',
              title: 'Datos clínicos',
              order: 2,
              style: SectionStyle.narrative,
            ),
          ],
          fields: const [
            FieldDefinition(
              key: 'historia_clinica',
              label: 'Nº Historia Clínica',
              description: 'Identificador alfanumérico de la historia clínica',
              sectionKey: 'identificacion',
              order: 1,
              type: FieldType.text,
              subtype: FieldSubtype.identifier,
              pii: true,
              required: true,
              validation: FieldValidation(maxLength: 32, pattern: r'^[A-Z0-9-]+$'),
            ),
            FieldDefinition(
              key: 'fecha_ingreso',
              label: 'Fecha y hora de ingreso',
              description: 'Momento exacto de admisión hospitalaria',
              sectionKey: 'identificacion',
              order: 2,
              type: FieldType.datetime,
              required: true,
            ),
            FieldDefinition(
              key: 'edad',
              label: 'Edad',
              description: 'Edad del paciente en años cumplidos',
              sectionKey: 'identificacion',
              order: 3,
              type: FieldType.number,
              unit: 'años',
              required: true,
              validation: FieldValidation(min: 0, max: 130, integer: true),
            ),
            FieldDefinition(
              key: 'temperatura',
              label: 'Temperatura corporal',
              description: 'Temperatura medida en grados Celsius',
              sectionKey: 'clinica',
              order: 4,
              type: FieldType.number,
              unit: '°C',
              validation: FieldValidation(min: 30.0, max: 45.0),
            ),
            FieldDefinition(
              key: 'fecha_inicio',
              label: 'Fecha de inicio de síntomas',
              sectionKey: 'clinica',
              order: 5,
              type: FieldType.date,
            ),
            FieldDefinition(
              key: 'alergias_conocidas',
              label: 'Refiere alergias',
              sectionKey: 'clinica',
              order: 6,
              type: FieldType.boolean,
              defaultValue: false,
            ),
            FieldDefinition(
              key: 'gravedad',
              label: 'Gravedad inicial',
              sectionKey: 'clinica',
              order: 7,
              type: FieldType.select,
              required: true,
              defaultValue: 'leve',
              options: [
                FieldOption(value: 'leve', label: 'Leve', synonyms: ['baja']),
                FieldOption(value: 'moderada', label: 'Moderada'),
                FieldOption(value: 'grave', label: 'Grave', synonyms: ['crítica']),
              ],
            ),
            FieldDefinition(
              key: 'sintomas',
              label: 'Síntomas presentes',
              sectionKey: 'clinica',
              order: 8,
              type: FieldType.multiselect,
              options: [
                FieldOption(value: 'fiebre', label: 'Fiebre'),
                FieldOption(value: 'tos', label: 'Tos'),
                FieldOption(value: 'disnea', label: 'Disnea'),
              ],
            ),
            FieldDefinition(
              key: 'resumen',
              label: 'Resumen clínico',
              sectionKey: 'clinica',
              order: 9,
              type: FieldType.multiline,
              aiHints: ['resumen', 'evolución'],
            ),
          ],
        );

    test('acepta una TemplateVersion con los 8 tipos y preserva round-trip JSON', () {
      final ver = buildCompleteVersion();
      expect(templateValidator.validateVersion(ver), isEmpty);

      final parsed = TemplateVersion.fromJsonString(ver.toJsonString());
      expect(parsed.fields.length, 9);
      expect(parsed.fieldByKey('historia_clinica')!.subtype, FieldSubtype.identifier);
      expect(parsed.fieldByKey('historia_clinica')!.pii, isTrue);
      expect(parsed.fieldByKey('edad')!.validation!.integer, isTrue);
      expect(parsed.fieldByKey('sintomas')!.cardinality, FieldCardinality.many);
      expect(parsed.fieldByKey('gravedad')!.cardinality, FieldCardinality.one);
      expect(parsed.orderedSections.first.style, SectionStyle.table);
    });

    test('detecta contract_version inválido, claves duplicadas, section_key inexistente y reglas inválidas', () {
      final bad = TemplateVersion(
        id: '',
        templateId: 'tpl-1',
        version: 0,
        contractVersion: 99,
        title: '',
        createdAt: DateTime.utc(2026, 1, 1),
        sections: const [
          SectionDefinition(key: 's1', title: 'S1', order: 1),
          SectionDefinition(key: 's1', title: 'S1 dup', order: 2),
        ],
        fields: const [
          FieldDefinition(
            key: 'BadKey',
            label: '',
            order: -1,
            type: FieldType.number,
            sectionKey: 'no_existe',
            subtype: FieldSubtype.identifier,
            validation: FieldValidation(min: 100, max: 10, maxLength: 0),
          ),
          FieldDefinition(
            key: 'sel',
            label: 'Select roto',
            order: 1,
            type: FieldType.select,
            options: [FieldOption(value: 'solo_uno', label: 'Solo uno')],
            defaultValue: 'inexistente',
          ),
          FieldDefinition(
            key: 'sel',
            label: 'Clave duplicada',
            order: 2,
            type: FieldType.text,
            validation: FieldValidation(integer: true, pattern: '[unclosed'),
          ),
        ],
      );

      final codes = templateValidator.validateVersion(bad).map((i) => i.code).toSet();
      expect(
        codes,
        containsAll([
          'unsupported_contract_version',
          'empty_id',
          'invalid_version',
          'empty_title',
          'duplicate_section_key',
          'invalid_key',
          'empty_label',
          'invalid_order',
          'unknown_section_key',
          'invalid_subtype_for_type',
          'invalid_range',
          'invalid_max_length',
          'insufficient_options',
          'invalid_default_value',
          'duplicate_field_key',
          'numeric_rule_on_non_number',
          'invalid_regex',
        ]),
      );
      expect(
        () => templateValidator.validateVersionOrThrow(bad),
        throwsA(isA<TemplateValidationException>()),
      );
    });
  });

  group('NoteValidator — draft vs finalized, tipos estrictos y extracción ML', () {
    final version = TemplateVersion(
      id: 'ver-1',
      templateId: 'tpl-1',
      version: 1,
      title: 'Ingreso',
      createdAt: DateTime.utc(2026, 1, 1),
      fields: const [
        FieldDefinition(
          key: 'motivo',
          label: 'Motivo',
          order: 1,
          type: FieldType.text,
          required: true,
          validation: FieldValidation(maxLength: 50),
        ),
        FieldDefinition(
          key: 'edad',
          label: 'Edad',
          order: 2,
          type: FieldType.number,
          validation: FieldValidation(min: 0, max: 120, integer: true),
        ),
        FieldDefinition(
          key: 'fecha',
          label: 'Fecha',
          order: 3,
          type: FieldType.date,
        ),
        FieldDefinition(
          key: 'hora_ingreso',
          label: 'Hora ingreso',
          order: 4,
          type: FieldType.datetime,
        ),
        FieldDefinition(
          key: 'sintomas',
          label: 'Síntomas',
          order: 5,
          type: FieldType.multiselect,
          options: [
            FieldOption(value: 'fiebre', label: 'Fiebre'),
            FieldOption(value: 'tos', label: 'Tos'),
          ],
        ),
      ],
    );

    test('permite campos requeridos vacíos en draft pero los exige en finalized', () {
      final draft = Note(
        id: 'n-1',
        templateId: 'tpl-1',
        templateVersion: 1,
        title: 'Borrador cama 3',
        status: NoteStatus.draft,
        createdAt: DateTime.utc(2026, 1, 2),
        updatedAt: DateTime.utc(2026, 1, 2),
        values: const [],
      );
      expect(noteValidator.validateNote(draft, version), isEmpty);

      final finalizedEmpty = Note(
        id: 'n-1',
        templateId: 'tpl-1',
        templateVersion: 1,
        title: 'Finalizada incompleta',
        status: NoteStatus.finalized,
        createdAt: DateTime.utc(2026, 1, 2),
        updatedAt: DateTime.utc(2026, 1, 2),
        values: const [],
      );
      expect(
        noteValidator.validateNote(finalizedEmpty, version).map((e) => e.code),
        contains('required_field_missing'),
      );
    });

    test('rechaza enteros con decimales, fechas inexistentes (29 feb no bisiesto) y opciones inválidas', () {
      final invalidNote = Note(
        id: 'n-2',
        templateId: 'tpl-1',
        templateVersion: 1,
        title: 'Nota con errores',
        status: NoteStatus.finalized,
        createdAt: DateTime.utc(2026, 1, 2),
        updatedAt: DateTime.utc(2026, 1, 2),
        values: const [
          NoteFieldValue(fieldKey: 'motivo', fieldType: FieldType.text, value: 'Control'),
          NoteFieldValue(fieldKey: 'edad', fieldType: FieldType.number, value: 42.5),
          NoteFieldValue(fieldKey: 'fecha', fieldType: FieldType.date, value: '2026-02-29'),
          NoteFieldValue(
            fieldKey: 'hora_ingreso',
            fieldType: FieldType.datetime,
            value: '2026-03-10T25:99',
          ),
          NoteFieldValue(
            fieldKey: 'sintomas',
            fieldType: FieldType.multiselect,
            value: ['fiebre', 'inventado'],
          ),
        ],
      );

      final codes = noteValidator.validateNote(invalidNote, version).map((e) => e.code).toSet();
      expect(
        codes,
        containsAll([
          'integer_required',
          'invalid_date',
          'invalid_datetime',
          'invalid_option',
        ]),
      );
    });

    test('serializa y deserializa TemplateExtractionPayload (ml-extraction.v1)', () {
      const payload = TemplateExtractionPayload(
        templateId: 'soap',
        templateVersion: 1,
        engine: 'mednexo-fieldmap-v1',
        fields: [
          FieldExtractionResult(
            fieldKey: 'ta_sistolica',
            value: 145,
            confidence: 0.94,
            status: ExtractionStatus.exact,
            needsReview: false,
            sourceSpans: [ExtractionSpan(start: 12, end: 15, text: '145')],
          ),
          FieldExtractionResult(
            fieldKey: 'alergias',
            value: null,
            confidence: 0.99,
            status: ExtractionStatus.empty,
            needsReview: false,
          ),
        ],
      );

      final restored = TemplateExtractionPayload.fromJson(payload.toJson());
      expect(restored.templateId, 'soap');
      expect(restored.fields.length, 2);
      expect(restored.fields.first.sourceSpans.single, const ExtractionSpan(start: 12, end: 15, text: '145'));
      expect(restored.fields.last.status, ExtractionStatus.empty);
      expect(restored.fields.last.value, isNull);
    });
  });
}
