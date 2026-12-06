import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/templates/models/field_definition.dart';
import 'package:mednexo/templates/models/field_type.dart';
import 'package:mednexo/templates/models/section_definition.dart';
import 'package:mednexo/templates/models/template_anchor.dart';
import 'package:mednexo/templates/models/template_layout.dart';
import 'package:mednexo/templates/models/template_models.dart';
import 'package:mednexo/templates/validation/template_validator.dart';

TemplateVersion _baseVersion({
  List<TemplateAnchor> anchors = const [],
  TemplateLayout layout = TemplateLayout.defaults,
  String? sourceImageRef,
  String? sourceText,
  int contractVersion = kTemplateContractVersion,
}) {
  return TemplateVersion(
    id: 'ver-1',
    templateId: 'tpl-1',
    version: 1,
    contractVersion: contractVersion,
    title: 'Evolución',
    createdAt: DateTime.utc(2026, 12, 5),
    sections: const [
      SectionDefinition(key: 'signos', title: 'Signos', order: 1),
      SectionDefinition(key: 'plan', title: 'Plan', order: 2),
    ],
    fields: const [
      FieldDefinition(
        key: 'ta_sistolica',
        label: 'TA Sistólica',
        order: 1,
        type: FieldType.number,
        sectionKey: 'signos',
      ),
      FieldDefinition(
        key: 'plan_manejo',
        label: 'Plan',
        order: 2,
        type: FieldType.multiline,
        sectionKey: 'plan',
      ),
    ],
    anchors: anchors,
    layout: layout,
    sourceImageRef: sourceImageRef,
    sourceText: sourceText,
  );
}

TemplateAnchor _anchor({
  String id = 'a1',
  String? fieldKey = 'ta_sistolica',
  String? sectionKey,
  AnchorBBox bbox = const AnchorBBox(x: 0.1, y: 0.1, w: 0.2, h: 0.1),
  int page = 1,
  int order = 1,
}) =>
    TemplateAnchor(
      id: id,
      fieldKey: fieldKey,
      sectionKey: sectionKey,
      bbox: bbox,
      page: page,
      order: order,
      exampleText: 'TA: 145/90',
    );

void main() {
  const validator = TemplateValidator();

  group('TemplateAnchor y layout v2', () {
    test('acepta anclas y layout válidos', () {
      final version = _baseVersion(
        anchors: [
          _anchor(),
          _anchor(
            id: 'a2',
            fieldKey: null,
            sectionKey: 'plan',
            bbox: const AnchorBBox(x: 0.1, y: 0.6, w: 0.8, h: 0.2),
            order: 2,
          ),
        ],
        layout: const TemplateLayout(
          page: PageLayout(marginsMm: 12),
          fieldColors: {
            'ta_sistolica': TemplateColorToken.verde,
            'plan_manejo': TemplateColorToken.violeta,
          },
          sectionOrder: ['signos', 'plan'],
        ),
      );

      expect(validator.validateVersion(version), isEmpty);
    });

    test('rechaza bbox fuera de rango y solapamiento con el borde', () {
      final version = _baseVersion(
        anchors: [
          _anchor(bbox: const AnchorBBox(x: 0.9, y: 0.1, w: 0.2, h: 0.1)),
          _anchor(id: 'a2', bbox: const AnchorBBox(x: -0.1, y: 0.1, w: 0.1, h: 0.1)),
        ],
      );
      final codes =
          validator.validateVersion(version).map((i) => i.code).toSet();
      expect(codes, contains('invalid_bbox'));
    });

    test('rechaza id duplicado y ancla sin target o con ambos', () {
      final version = _baseVersion(
        anchors: [
          _anchor(),
          _anchor(id: 'a1'),
          _anchor(id: 'a3', fieldKey: null, sectionKey: null),
          _anchor(id: 'a4', fieldKey: 'ta_sistolica', sectionKey: 'plan'),
        ],
      );
      final codes =
          validator.validateVersion(version).map((i) => i.code).toSet();
      expect(codes, contains('duplicate_anchor_id'));
      expect(codes, contains('anchor_target_required'));
    });

    test('rechaza field_key/section_key inexistentes', () {
      final version = _baseVersion(
        anchors: [
          _anchor(fieldKey: 'no_existe'),
          _anchor(id: 'a2', fieldKey: null, sectionKey: 'no_existe'),
        ],
      );
      final codes =
          validator.validateVersion(version).map((i) => i.code).toSet();
      expect(codes, contains('unknown_anchor_field'));
      expect(codes, contains('unknown_anchor_section'));
    });

    test('rechaza colores de campo inexistente y section_order incompleto', () {
      final version = _baseVersion(
        layout: const TemplateLayout(
          fieldColors: {'no_existe': TemplateColorToken.rojo},
          sectionOrder: ['signos'],
        ),
      );
      final codes =
          validator.validateVersion(version).map((i) => i.code).toSet();
      expect(codes, contains('unknown_color_field'));
      expect(codes, contains('missing_section_order'));
    });

    test('rechaza source_image_ref con path o URL', () {
      final version = _baseVersion(sourceImageRef: '/tmp/foto.jpg');
      final codes =
          validator.validateVersion(version).map((i) => i.code).toSet();
      expect(codes, contains('invalid_source_image_ref'));
    });

    test('round-trip conserva anclas, layout, source y metadata de sync', () {
      final version = _baseVersion(
        anchors: [_anchor()],
        layout: const TemplateLayout(
          page: PageLayout(marginsMm: 10),
          fieldColors: {'ta_sistolica': TemplateColorToken.azul},
          sectionOrder: ['signos', 'plan'],
        ),
        sourceImageRef: 'sha256:abc123',
        sourceText: 'TA: 145/90',
      );
      final parsed = TemplateVersion.fromJsonString(version.toJsonString());
      expect(parsed.anchors, version.anchors);
      expect(parsed.layout, version.layout);
      expect(parsed.sourceImageRef, version.sourceImageRef);
      expect(parsed.sourceText, version.sourceText);

      final template = Template(
        id: 'tpl-1',
        origin: TemplateOrigin.user,
        currentVersion: 1,
        revision: 4,
        deletedAt: DateTime.utc(2026, 12, 5),
        createdAt: DateTime.utc(2026, 12, 5),
        updatedAt: DateTime.utc(2026, 12, 5),
        versions: [version],
      );
      final parsedTemplate = Template.fromJsonString(template.toJsonString());
      expect(parsedTemplate.revision, 4);
      expect(parsedTemplate.deletedAt, template.deletedAt);
    });

    test('migra v1 a v2 con valores por defecto', () {
      final v1 = _baseVersion(contractVersion: kTemplateContractVersionV1);
      final migrated = v1.migratedToV2();
      expect(migrated.contractVersion, kTemplateContractVersion);
      expect(migrated.anchors, isEmpty);
      expect(migrated.layout, TemplateLayout.defaults);
    });
  });
}
