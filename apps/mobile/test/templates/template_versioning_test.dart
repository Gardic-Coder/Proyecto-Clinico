import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/templates/templates.dart';

void main() {
  const versioning = TemplateVersioningService();
  const noteValidator = NoteValidator();

  Template buildUserTemplate() {
    final ts = DateTime.utc(2026, 1, 1);
    return Template(
      id: 'tpl-user-1',
      origin: TemplateOrigin.user,
      currentVersion: 1,
      createdAt: ts,
      updatedAt: ts,
      versions: [
        TemplateVersion(
          id: 'ver-1',
          templateId: 'tpl-user-1',
          version: 1,
          title: 'Control Rápido',
          description: 'Plantilla de consulta breve.',
          createdAt: ts,
          sections: const [
            SectionDefinition(key: 'datos', title: 'Datos', order: 1),
          ],
          fields: const [
            FieldDefinition(
              key: 'motivo',
              label: 'Motivo',
              sectionKey: 'datos',
              order: 1,
              type: FieldType.text,
              required: true,
            ),
            FieldDefinition(
              key: 'conducta',
              label: 'Conducta',
              sectionKey: 'datos',
              order: 2,
              type: FieldType.select,
              required: true,
              options: [
                FieldOption(value: 'alta', label: 'Alta'),
                FieldOption(value: 'control', label: 'Control'),
              ],
            ),
          ],
        ),
      ],
    );
  }

  group('TemplateVersioningService — Copy-on-Write y actualización semilla', () {
    test('edición sin notas asociadas actualiza la versión activa in-place', () {
      final tpl = buildUserTemplate();
      final v1 = tpl.activeVersion!;
      final edited = v1.copyWith(
        fields: [
          ...v1.fields,
          const FieldDefinition(
            key: 'observaciones',
            label: 'Observaciones',
            sectionKey: 'datos',
            order: 3,
            type: FieldType.multiline,
          ),
        ],
      );

      final outcome = versioning.applyEdit(
        template: tpl,
        editedDraft: edited,
        hasAssociatedNotes: false,
        newVersionId: 'ver-2',
        now: DateTime.utc(2026, 1, 5),
      );

      expect(outcome.createdNewVersion, isFalse);
      expect(outcome.template.currentVersion, 1);
      expect(outcome.template.versions.length, 1);
      expect(outcome.template.activeVersion!.fields.length, 3);
    });

    test('edición puramente cosmética con notas asociadas no duplica versión', () {
      final tpl = buildUserTemplate();
      final v1 = tpl.activeVersion!;
      final cosmetic = v1.copyWith(
        title: 'Control Rápido (renombrado)',
        fields: [
          v1.fields[0].copyWith(label: 'Motivo de la consulta'),
          v1.fields[1],
        ],
      );

      expect(versioning.hasStructuralChanges(v1, cosmetic), isFalse);

      final outcome = versioning.applyEdit(
        template: tpl,
        editedDraft: cosmetic,
        hasAssociatedNotes: true,
        newVersionId: 'ver-2',
        now: DateTime.utc(2026, 1, 5),
      );

      expect(outcome.createdNewVersion, isFalse);
      expect(outcome.template.currentVersion, 1);
      expect(outcome.template.activeVersion!.title, 'Control Rápido (renombrado)');
    });

    test('edición estructural con notas asociadas crea v2 y conserva v1 intacta', () {
      final tpl = buildUserTemplate();
      final v1 = tpl.activeVersion!;

      // Nota histórica creada con v1.
      final historicalNote = Note(
        id: 'note-1',
        templateId: tpl.id,
        templateVersion: 1,
        title: 'Nota histórica',
        status: NoteStatus.finalized,
        createdAt: DateTime.utc(2026, 1, 2),
        updatedAt: DateTime.utc(2026, 1, 2),
        values: const [
          NoteFieldValue(fieldKey: 'motivo', fieldType: FieldType.text, value: 'Control'),
          NoteFieldValue(fieldKey: 'conducta', fieldType: FieldType.select, value: 'alta'),
        ],
      );

      // Cambio estructural: añade nuevo campo obligatorio y nueva opción.
      final structuralEdit = v1.copyWith(
        fields: [
          v1.fields[0],
          v1.fields[1].copyWith(
            options: const [
              FieldOption(value: 'alta', label: 'Alta'),
              FieldOption(value: 'control', label: 'Control'),
              FieldOption(value: 'ingreso', label: 'Ingreso'),
            ],
          ),
          const FieldDefinition(
            key: 'diagnostico',
            label: 'Diagnóstico',
            sectionKey: 'datos',
            order: 3,
            type: FieldType.multiline,
            required: true,
          ),
        ],
      );

      final outcome = versioning.applyEdit(
        template: tpl,
        editedDraft: structuralEdit,
        hasAssociatedNotes: true,
        newVersionId: 'ver-2',
        now: DateTime.utc(2026, 1, 10),
      );

      expect(outcome.createdNewVersion, isTrue);
      expect(outcome.template.currentVersion, 2);
      expect(outcome.template.versions.length, 2);
      expect(outcome.template.versionByNumber(1)!.fields.length, 2);
      expect(outcome.template.versionByNumber(2)!.fields.length, 3);

      // La nota histórica sigue validando 100 % contra v1 intacta.
      expect(
        noteValidator.validateNote(
          historicalNote,
          outcome.template.versionByNumber(1)!,
        ),
        isEmpty,
      );
    });

    test('upgradeSeedTemplate es idempotente y crea versión nueva cuando mejora', () {
      final ts = DateTime.utc(2026, 1, 1);
      final seed = Template(
        id: 'seed-soap',
        slug: 'soap',
        origin: TemplateOrigin.seed,
        currentVersion: 1,
        createdAt: ts,
        updatedAt: ts,
        versions: [
          TemplateVersion(
            id: 'seed-soap-v1',
            templateId: 'seed-soap',
            slug: 'soap',
            version: 1,
            title: 'Nota SOAP',
            createdAt: ts,
            fields: const [
              FieldDefinition(
                key: 'motivo',
                label: 'Motivo',
                order: 1,
                type: FieldType.text,
                required: true,
              ),
            ],
          ),
        ],
      );

      final same = versioning.upgradeSeedTemplate(
        existing: seed,
        incomingSeedVersion: seed.activeVersion!,
        newVersionId: 'seed-soap-v2',
      );
      expect(same.createdNewVersion, isFalse);
      expect(same.template.currentVersion, 1);

      final improved = versioning.upgradeSeedTemplate(
        existing: seed,
        incomingSeedVersion: seed.activeVersion!.copyWith(
          fields: [
            ...seed.activeVersion!.fields,
            const FieldDefinition(
              key: 'plan',
              label: 'Plan',
              order: 2,
              type: FieldType.multiline,
            ),
          ],
        ),
        newVersionId: 'seed-soap-v2',
        now: DateTime.utc(2026, 2, 1),
      );
      expect(improved.createdNewVersion, isTrue);
      expect(improved.template.currentVersion, 2);
      expect(improved.template.versions.length, 2);
    });
  });
}
