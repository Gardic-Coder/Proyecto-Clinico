import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/ai/heuristic_field_mapper.dart';
import 'package:mednexo/templates/templates.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AssetTemplateSource & TemplateRegistry — carga declarativa y ciclo de vida', () {
    test('descubre automáticamente assets/templates/soap.json y permite búsqueda/clonado', () async {
      final registry = TemplateRegistry(
        officialSource: AssetTemplateSource(),
      );
      await registry.loadAll();

      final soap = registry.bySlug('soap');
      expect(soap, isNotNull);
      expect(soap!.origin, TemplateOrigin.seed);
      expect(soap.activeVersion!.title, 'Nota SOAP');
      expect(soap.activeVersion!.orderedSections.length, 4);
      expect(soap.activeVersion!.orderedFields.length, 9);

      // Búsqueda insensible a tildes y por etiquetas de campos.
      expect(registry.search('impresion diagnostica').map((t) => t.slug), contains('soap'));
      expect(registry.search('SOAP').map((t) => t.id), contains(soap.id));

      // Duplicar semilla a plantilla editable del usuario.
      final custom = await registry.duplicateAsUserTemplate(
        sourceTemplateId: soap.id,
        newTemplateId: 'tpl-user-soap',
        newVersionId: 'ver-user-soap-1',
        newTitle: 'Mi SOAP de Guardia',
        now: DateTime.utc(2026, 3, 1),
      );
      expect(custom.origin, TemplateOrigin.user);
      expect(custom.currentVersion, 1);
      expect(registry.userTemplates().map((t) => t.id), equals(['tpl-user-soap']));

      // Editar plantilla de usuario con Copy-on-Write.
      final edited = custom.activeVersion!.copyWith(
        fields: [
          ...custom.activeVersion!.fields,
          const FieldDefinition(
            key: 'cama',
            label: 'Cama',
            description: 'Número o código de cama hospitalaria',
            sectionKey: 's',
            order: 10,
            type: FieldType.text,
          ),
        ],
      );
      final editOutcome = await registry.applyEdit(
        templateId: custom.id,
        editedDraft: edited,
        hasAssociatedNotes: true,
        newVersionId: 'ver-user-soap-2',
        now: DateTime.utc(2026, 3, 2),
      );
      expect(editOutcome.createdNewVersion, isTrue);
      expect(registry.byId(custom.id)!.currentVersion, 2);

      // Protege plantillas semilla contra edición directa y borrado.
      await expectLater(
        () => registry.applyEdit(
          templateId: soap.id,
          editedDraft: soap.activeVersion!,
          hasAssociatedNotes: false,
          newVersionId: 'x',
        ),
        throwsA(
          isA<TemplateRegistryException>()
              .having((e) => e.code, 'code', 'seed_immutable'),
        ),
      );
      await expectLater(
        () => registry.removeUserTemplate(soap.id),
        throwsA(
          isA<TemplateRegistryException>()
              .having((e) => e.code, 'code', 'seed_protected'),
        ),
      );

      // Soft-archive oculta por defecto pero mantiene visible con includeArchived.
      await registry.archiveUserTemplate(custom.id);
      expect(registry.userTemplates(), isEmpty);
      expect(registry.userTemplates(includeArchived: true).length, 1);

      // Export e import JSON round-trip.
      final exported = registry.exportToJson(custom.id);
      final reimported = await registry.importUserTemplateFromJson(
        Template.fromJsonString(exported).copyWith(
          id: 'tpl-user-imported',
          clearArchivedAt: true,
          versions: [
            custom.activeVersion!.copyWith(
              id: 'ver-imp-1',
              templateId: 'tpl-user-imported',
              version: 1,
            ),
          ],
          currentVersion: 1,
        ).toJsonString(),
      );
      expect(reimported.id, 'tpl-user-imported');
      expect(await registry.removeUserTemplate('tpl-user-imported'), isTrue);
    });
  });

  group('MlSchemaAdapter — alineación 1:1 con mednexo-ml y HeuristicFieldMapper', () {
    test('proyecta TemplateVersion al esquema exacto de mednexo-ml (#60/#67)', () {
      final version = TemplateVersion(
        id: 'ver-ml-1',
        templateId: 'tpl_personalizada_1',
        version: 2,
        title: 'Ficha de Guardia',
        description: 'Plantilla creada por usuario para prueba de extractor ML.',
        createdAt: DateTime.utc(2026, 4, 1),
        sections: const [
          SectionDefinition(
            key: 'datos_paciente',
            title: 'Datos',
            order: 1,
            style: SectionStyle.table,
          ),
        ],
        fields: const [
          FieldDefinition(
            key: 'cedula',
            label: 'Cédula',
            description: 'Documento de identidad del paciente',
            sectionKey: 'datos_paciente',
            order: 1,
            type: FieldType.text,
            subtype: FieldSubtype.identifier,
            pii: true,
            required: true,
          ),
          FieldDefinition(
            key: 'edad',
            label: 'Edad',
            sectionKey: 'datos_paciente',
            order: 2,
            type: FieldType.number,
            unit: 'años',
            validation: FieldValidation(min: 0, max: 120, integer: true),
          ),
          FieldDefinition(
            key: 'glucemia',
            label: 'Glucemia',
            sectionKey: 'datos_paciente',
            order: 3,
            type: FieldType.number,
            unit: 'mg/dL',
          ),
          FieldDefinition(
            key: 'hora_toma',
            label: 'Fecha y hora de toma',
            sectionKey: 'datos_paciente',
            order: 4,
            type: FieldType.datetime,
          ),
          FieldDefinition(
            key: 'sintomas',
            label: 'Síntomas',
            sectionKey: 'datos_paciente',
            order: 5,
            type: FieldType.multiselect,
            options: [
              FieldOption(value: 'fiebre', label: 'Fiebre'),
              FieldOption(value: 'tos', label: 'Tos'),
            ],
          ),
          // Campo sin sección: debe caer en sección sintética "general".
          FieldDefinition(
            key: 'nota_libre',
            label: 'OK',
            order: 6,
            type: FieldType.multiline,
          ),
        ],
      );

      final ml = MlSchemaAdapter.toMednexoMlSchema(version);

      expect(RegExp(r'^[a-z0-9][a-z0-9-]{2,63}$').hasMatch(ml['template_id'] as String), isTrue);
      expect(ml['version'], '2.0');
      expect(ml['language'], 'es');

      final sections = ml['sections'] as List<dynamic>;
      expect(sections.length, 2);
      expect(sections[0]['section_id'], 'datos_paciente');
      expect(sections[0]['style'], 'table');
      expect(sections[1]['section_id'], 'general');

      final fields = (sections[0]['fields'] as List<dynamic>).cast<Map<String, dynamic>>();
      final byId = {for (final f in fields) f['field_id'] as String: f};

      expect(byId['cedula']!['type'], 'identifier');
      expect(byId['cedula']!['pii'], isTrue);
      expect(byId['edad']!['type'], 'integer');
      expect(byId['edad']!['unit'], 'años');
      expect(byId['glucemia']!['type'], 'decimal');
      expect(byId['hora_toma']!['type'], 'datetime');
      expect(byId['sintomas']!['type'], 'enum');
      expect(byId['sintomas']!['cardinality'], 'many');
      expect(byId['sintomas']!['enum'], equals(['fiebre', 'tos']));

      // Descripción mínima >= 3 caracteres incluso cuando el label tiene 2 chars ("OK").
      final generalField = (sections[1]['fields'] as List<dynamic>).single as Map<String, dynamic>;
      expect((generalField['description'] as String).length, greaterThanOrEqualTo(3));
    });

    test('puente toHeuristicTemplateSpec ejecuta HeuristicFieldMapper sobre soap.json real', () async {
      final registry = TemplateRegistry(
        officialSource: AssetTemplateSource(),
      );
      await registry.loadAll();
      final soapVersion = registry.bySlug('soap')!.activeVersion!;

      final spec = MlSchemaAdapter.toHeuristicTemplateSpec(soapVersion);
      const mapper = HeuristicFieldMapper();
      final result = mapper.mapText(
        text: 'Motivo de consulta: cefalea intensa.\n'
            'TA: 140/90 mmHg. Temperatura: 37.2 °C. Afebril.\n'
            'Impresión diagnóstica: crisis hipertensiva leve.\n'
            'Conducta: manejo ambulatorio.',
        template: spec,
      );

      expect(
        result.suggestions['motivo_consulta']?.value.toString().toLowerCase(),
        contains('cefalea'),
      );
      expect(result.suggestions['ta_sistolica']?.value, 140);
      expect(result.suggestions['fiebre']?.value, isFalse);
      expect(result.suggestions['conducta']?.value, 'ambulatorio');
    });
  });
}
