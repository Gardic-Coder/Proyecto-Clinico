import 'package:flutter/material.dart';

import '../../design_system/tokens/app_colors.dart';
import '../../templates/models/field_definition.dart';
import '../../templates/models/field_type.dart';
import '../../templates/models/template_models.dart';

/// Identidad visual de un campo: color + icono + etiqueta.
///
/// Nunca se comunica el campo solo con color; la etiqueta y el icono son
/// obligatorios en la libreta y la leyenda.
class FieldStyle {
  const FieldStyle({
    required this.field,
    required this.color,
    required this.icon,
  });

  final FieldDefinition field;
  final Color color;
  final IconData icon;

  String get key => field.key;
  String get label => field.label;
}

/// Campos de la plantilla con una paleta accesible y estable por orden.
Map<String, FieldStyle> buildFieldStyles(
  TemplateVersion version,
  ColorScheme scheme,
) {
  final ordered = version.orderedFields;
  final result = <String, FieldStyle>{};
  for (var i = 0; i < ordered.length; i++) {
    final field = ordered[i];
    final color = AppFieldPalette.colorAt(i, brightness: scheme.brightness);
    result[field.key] = FieldStyle(
      field: field,
      color: color,
      icon: _iconFor(field.type),
    );
  }
  return result;
}

IconData _iconFor(FieldType type) => switch (type) {
      FieldType.text => Icons.short_text,
      FieldType.multiline => Icons.notes,
      FieldType.number => Icons.tag,
      FieldType.date => Icons.calendar_today_outlined,
      FieldType.datetime => Icons.event_outlined,
      FieldType.boolean => Icons.check_box_outlined,
      FieldType.select => Icons.radio_button_checked,
      FieldType.multiselect => Icons.checklist,
    };
