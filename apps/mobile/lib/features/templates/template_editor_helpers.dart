import 'package:flutter/material.dart';

import '../../templates/models/field_type.dart';

/// Etiqueta legible en español para cada [FieldType] del Contrato `v1`.
String fieldTypeLabel(FieldType type) {
  return switch (type) {
    FieldType.text => 'Texto corto',
    FieldType.multiline => 'Texto largo',
    FieldType.number => 'Número',
    FieldType.date => 'Fecha',
    FieldType.datetime => 'Fecha y hora',
    FieldType.select => 'Selección única',
    FieldType.multiselect => 'Selección múltiple',
    FieldType.boolean => 'Sí / No',
  };
}

/// Icono Material representativo para cada [FieldType].
IconData fieldTypeIcon(FieldType type) {
  return switch (type) {
    FieldType.text => Icons.short_text,
    FieldType.multiline => Icons.notes_outlined,
    FieldType.number => Icons.pin_outlined,
    FieldType.date => Icons.calendar_today_outlined,
    FieldType.datetime => Icons.schedule_outlined,
    FieldType.select => Icons.radio_button_checked_outlined,
    FieldType.multiselect => Icons.checklist_outlined,
    FieldType.boolean => Icons.toggle_on_outlined,
  };
}

/// Genera una clave válida para [TemplateValidator] (`^[a-z][a-z0-9_]{0,63}$`)
/// a partir de una etiqueta humana, garantizando unicidad contra [existingKeys].
String slugifyTemplateKey(
  String rawLabel, {
  required Set<String> existingKeys,
  String fallbackPrefix = 'campo',
}) {
  const replacements = {
    'á': 'a',
    'é': 'e',
    'í': 'i',
    'ó': 'o',
    'ú': 'u',
    'ü': 'u',
    'ñ': 'n',
  };
  var s = rawLabel.trim().toLowerCase();
  replacements.forEach((k, v) => s = s.replaceAll(k, v));
  s = s.replaceAll(RegExp(r'[^a-z0-9]+'), '_');
  s = s.replaceAll(RegExp(r'^_+|_+$'), '');
  if (s.isEmpty || !RegExp(r'^[a-z]').hasMatch(s)) {
    s = s.isEmpty ? fallbackPrefix : '${fallbackPrefix}_$s';
  }
  if (s.length > 56) {
    s = s.substring(0, 56).replaceAll(RegExp(r'_+$'), '');
  }
  var candidate = s;
  var suffix = 2;
  while (existingKeys.contains(candidate)) {
    candidate = '${s}_$suffix';
    suffix++;
  }
  return candidate;
}

/// Genera un valor de opción válido para `select` / `multiselect`.
String slugifyOptionValue(
  String rawLabel, {
  required Set<String> existingValues,
}) {
  return slugifyTemplateKey(
    rawLabel,
    existingKeys: existingValues,
    fallbackPrefix: 'opcion',
  );
}

int _idCounter = 0;

/// Genera un ID local único para una plantilla personalizada de usuario.
String generateUserTemplateId() {
  _idCounter++;
  final micros = DateTime.now().toUtc().microsecondsSinceEpoch;
  return 'tpl_user_${micros}_$_idCounter';
}

/// Genera un ID local único para una `TemplateVersion`.
String generateTemplateVersionId(String templateId, int version) {
  _idCounter++;
  final micros = DateTime.now().toUtc().microsecondsSinceEpoch;
  return '${templateId}_v${version}_${micros}_$_idCounter';
}
