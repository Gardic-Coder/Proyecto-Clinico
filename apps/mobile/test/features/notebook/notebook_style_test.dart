import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/features/notebook/notebook_style.dart';
import 'package:mednexo/templates/models/field_definition.dart';
import 'package:mednexo/templates/models/field_type.dart';
import 'package:mednexo/templates/models/template_models.dart';

TemplateVersion _version() => TemplateVersion(
      id: 'ver-1',
      templateId: 'tpl-1',
      version: 1,
      title: 'Nota',
      createdAt: DateTime.utc(2026, 12, 6),
      fields: const [
        FieldDefinition(key: 'motivo', label: 'Motivo', order: 1, type: FieldType.text),
        FieldDefinition(key: 'evolucion', label: 'Evolución', order: 2, type: FieldType.multiline),
        FieldDefinition(key: 'ta', label: 'TA', order: 3, type: FieldType.number),
        FieldDefinition(key: 'fecha', label: 'Fecha', order: 4, type: FieldType.date),
        FieldDefinition(key: 'fiebre', label: 'Fiebre', order: 5, type: FieldType.boolean),
        FieldDefinition(key: 'conducta', label: 'Conducta', order: 6, type: FieldType.select),
        FieldDefinition(key: 'dx', label: 'Diagnósticos', order: 7, type: FieldType.multiselect),
        FieldDefinition(key: 'hora', label: 'Hora', order: 8, type: FieldType.datetime),
      ],
    );

void main() {
  test('cada campo tiene color, icono y etiqueta accesibles', () {
    final styles = buildFieldStyles(
      _version(),
      ColorScheme.fromSeed(seedColor: const Color(0xFF00695C)),
    );
    expect(styles, hasLength(8));
    final icons = <IconData>{};
    final colors = <Color>{};
    for (final style in styles.values) {
      expect(style.label, isNotEmpty);
      expect(style.icon, isNotNull);
      icons.add(style.icon);
      colors.add(style.color);
    }
    expect(icons, hasLength(8));
    expect(colors, hasLength(8));
  });

  test('modo oscuro mantiene la paleta y las etiquetas', () {
    final styles = buildFieldStyles(
      _version(),
      ColorScheme.fromSeed(
        seedColor: const Color(0xFF00695C),
        brightness: Brightness.dark,
      ),
    );
    expect(styles.values.every((s) => s.label.isNotEmpty), isTrue);
  });
}
