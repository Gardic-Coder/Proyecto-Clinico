import 'package:flutter/material.dart';

import '../../design_system/design_system.dart';
import '../../templates/models/field_definition.dart';
import '../../templates/models/field_type.dart';
import '../../templates/models/note_models.dart';
import 'note_editor_validator.dart';

/// Formatea una fecha UTC a formato clínico compacto (`03/12/2026 14:30`).
String formatClinicalTimestamp(DateTime dt, {bool includeTime = true}) {
  final local = dt.toLocal();
  final d = local.day.toString().padLeft(2, '0');
  final m = local.month.toString().padLeft(2, '0');
  final y = local.year.toString();
  if (!includeTime) return '$d/$m/$y';
  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  return '$d/$m/$y · $hh:$mm';
}

/// Formatea una cadena ISO de fecha (`YYYY-MM-DD` o ISO-8601 completo) a
/// formato clínico legible para el usuario.
String formatClinicalDateString(String raw, {required bool withTime}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  final parsed = DateTime.tryParse(trimmed);
  if (parsed == null) return trimmed;
  final d = parsed.day.toString().padLeft(2, '0');
  final m = parsed.month.toString().padLeft(2, '0');
  final y = parsed.year.toString().padLeft(4, '0');
  if (!withTime) return '$d/$m/$y';
  final hh = parsed.hour.toString().padLeft(2, '0');
  final mm = parsed.minute.toString().padLeft(2, '0');
  return '$d/$m/$y · $hh:$mm';
}

/// Formatea un valor tipado de campo para lectura en detalle o tarjetas.
String formatNoteFieldValue(
  FieldDefinition? definition,
  Object? rawValue,
) {
  if (rawValue == null) return '';
  if (rawValue is bool) return rawValue ? 'Sí' : 'No';
  if (rawValue is List) {
    final labels = rawValue.map((item) {
      final str = item.toString();
      if (definition != null) {
        for (final opt in definition.options) {
          if (opt.value == str) return opt.label;
        }
      }
      return str;
    }).where((s) => s.trim().isNotEmpty);
    return labels.join(', ');
  }
  if (rawValue is num) {
    final text = rawValue is int || rawValue == rawValue.roundToDouble()
        ? rawValue.toInt().toString()
        : rawValue.toString();
    final unit = definition?.unit;
    return (unit != null && unit.isNotEmpty) ? '$text $unit' : text;
  }
  final str = rawValue.toString().trim();
  if (str.isEmpty) return '';
  if (definition != null && definition.type == FieldType.select) {
    for (final opt in definition.options) {
      if (opt.value == str) return opt.label;
    }
  }
  if (definition != null &&
      (definition.type == FieldType.date ||
          definition.type == FieldType.datetime)) {
    return formatClinicalDateString(
      str,
      withTime: definition.type == FieldType.datetime,
    );
  }
  return str;
}

/// Construye un extracto breve del contenido de la nota para el listado.
String buildNoteExcerpt(Note note) {
  final parts = <String>[];
  for (final item in note.values) {
    final text = formatNoteFieldValue(null, item.value);
    if (text.isNotEmpty) {
      parts.add(text);
    }
    if (parts.length >= 2) break;
  }
  return parts.join(' · ');
}

/// Chip compacto de estado (`Borrador` / `Finalizada`).
class NoteStatusBadge extends StatelessWidget {
  const NoteStatusBadge({super.key, required this.status});

  final NoteStatus status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = MedNexoSemanticColors.of(context);
    final isFinalized = status == NoteStatus.finalized;

    final bg = isFinalized ? semantic.successContainer : semantic.surfaceSubtle;
    final fg = isFinalized
        ? semantic.onSuccessContainer
        : theme.colorScheme.onSurfaceVariant;
    final dotColor = isFinalized
        ? semantic.success
        : theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.7);

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xs + 2,
        vertical: AppSpacing.xxs,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: AppRadius.pillAll,
        border: Border.all(
          color: isFinalized
              ? semantic.success.withValues(alpha: 0.28)
              : semantic.borderSubtle,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: dotColor,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 5),
          Text(
            isFinalized ? 'Finalizada' : 'Borrador',
            style: theme.textTheme.labelSmall?.copyWith(
              color: fg,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// Input dinámico para cualquiera de los 8 [FieldType] del Contrato v1.
class NoteFieldInput extends StatelessWidget {
  const NoteFieldInput({
    super.key,
    required this.field,
    required this.value,
    required this.textController,
    required this.enforceRequired,
    required this.onChanged,
  });

  final FieldDefinition field;
  final Object? value;
  final TextEditingController? textController;
  final bool enforceRequired;
  final ValueChanged<Object?> onChanged;

  String get _labelText => field.required ? '${field.label} *' : field.label;

  String? get _helperText =>
      field.description != null && field.description!.trim().isNotEmpty
          ? field.description!.trim()
          : null;

  Future<String?> _pickDate(
    BuildContext context, {
    required bool withTime,
  }) async {
    final now = DateTime.now();
    final initial =
        (value is String ? DateTime.tryParse(value as String) : null) ?? now;
    final pickedDate = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(1900),
      lastDate: DateTime(2100),
    );
    if (pickedDate == null || !context.mounted) return null;

    if (!withTime) {
      final y = pickedDate.year.toString().padLeft(4, '0');
      final m = pickedDate.month.toString().padLeft(2, '0');
      final d = pickedDate.day.toString().padLeft(2, '0');
      return '$y-$m-$d';
    }

    final pickedTime = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    final combined = DateTime(
      pickedDate.year,
      pickedDate.month,
      pickedDate.day,
      pickedTime?.hour ?? 0,
      pickedTime?.minute ?? 0,
    );
    return combined.toIso8601String();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final allowNegative =
        field.validation?.min == null || field.validation!.min! < 0;

    return switch (field.type) {
      FieldType.text => TextFormField(
          key: ValueKey('field_${field.key}'),
          controller: textController,
          enableSuggestions: true,
          autocorrect: true,
          decoration: InputDecoration(
            labelText: _labelText,
            hintText: field.placeholder,
            helperText: _helperText,
            helperMaxLines: 2,
            suffixText: field.unit,
          ),
          maxLength: field.validation?.maxLength,
          onChanged: (v) => onChanged(v.trim().isEmpty ? null : v),
          validator: (raw) => NoteEditorValidator.validateField(
            field,
            raw,
            rawText: raw,
            enforceRequired: enforceRequired,
          ),
        ),
      FieldType.multiline => TextFormField(
          key: ValueKey('field_${field.key}'),
          controller: textController,
          minLines: 3,
          maxLines: 6,
          keyboardType: TextInputType.multiline,
          enableSuggestions: true,
          autocorrect: true,
          decoration: InputDecoration(
            labelText: _labelText,
            hintText: field.placeholder,
            helperText: _helperText,
            helperMaxLines: 2,
            alignLabelWithHint: true,
          ),
          maxLength: field.validation?.maxLength,
          onChanged: (v) => onChanged(v.trim().isEmpty ? null : v),
          validator: (raw) => NoteEditorValidator.validateField(
            field,
            raw,
            rawText: raw,
            enforceRequired: enforceRequired,
          ),
        ),
      FieldType.number => TextFormField(
          key: ValueKey('field_${field.key}'),
          controller: textController,
          style: AppTypography.tabular(theme.textTheme.bodyLarge!),
          keyboardType: TextInputType.numberWithOptions(
            decimal: !(field.validation?.integer ?? false),
            signed: allowNegative,
          ),
          decoration: InputDecoration(
            labelText: _labelText,
            hintText: field.placeholder,
            helperText: _helperText,
            helperMaxLines: 2,
            suffixText: field.unit,
          ),
          onChanged: (v) {
            final normalized = v.trim().replaceAll(',', '.');
            if (normalized.isEmpty) {
              onChanged(null);
              return;
            }
            final parsed = num.tryParse(normalized);
            if (parsed != null && parsed.isFinite) {
              onChanged(
                field.validation?.integer == true ? parsed.toInt() : parsed,
              );
            } else {
              // Mantiene el estado sucio consistente sin conservar un número
              // antiguo válido cuando el texto ingresado es inválido.
              onChanged(null);
            }
          },
          validator: (raw) => NoteEditorValidator.validateField(
            field,
            value,
            rawText: raw,
            enforceRequired: enforceRequired,
          ),
        ),
      FieldType.date || FieldType.datetime => FormField<String>(
          key: ValueKey('field_${field.key}'),
          initialValue: value?.toString(),
          validator: (v) => NoteEditorValidator.validateField(
            field,
            v ?? value?.toString(),
            enforceRequired: enforceRequired,
          ),
          builder: (state) {
            final current = value?.toString() ?? '';
            final withTime = field.type == FieldType.datetime;
            final display = current.isEmpty
                ? (field.placeholder ??
                    (withTime
                        ? 'Seleccionar fecha y hora'
                        : 'Seleccionar fecha'))
                : formatClinicalDateString(current, withTime: withTime);

            return InkWell(
              onTap: () async {
                final picked = await _pickDate(
                  context,
                  withTime: withTime,
                );
                if (picked == null) return;
                onChanged(picked);
                state.didChange(picked);
              },
              borderRadius: AppRadius.smAll,
              child: InputDecorator(
                decoration: InputDecoration(
                  labelText: _labelText,
                  helperText: _helperText,
                  helperMaxLines: 2,
                  errorText: state.errorText,
                  suffixIcon: current.isNotEmpty
                      ? IconButton(
                          tooltip: 'Limpiar',
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () {
                            onChanged(null);
                            state.didChange(null);
                          },
                        )
                      : Icon(
                          withTime
                              ? Icons.schedule_outlined
                              : Icons.calendar_today_outlined,
                          size: 18,
                        ),
                ),
                child: Text(
                  display,
                  style: current.isEmpty
                      ? theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        )
                      : AppTypography.tabular(
                          theme.textTheme.bodyMedium!.copyWith(
                            color: scheme.onSurface,
                          ),
                        ),
                ),
              ),
            );
          },
        ),
      FieldType.select => DropdownButtonFormField<String?>(
          key: ValueKey('field_${field.key}'),
          initialValue: field.options.any((o) => o.value == value?.toString())
              ? value?.toString()
              : null,
          decoration: InputDecoration(
            labelText: _labelText,
            hintText: field.placeholder ?? 'Seleccionar opción',
            helperText: _helperText,
            helperMaxLines: 2,
          ),
          items: [
            if (!field.required)
              DropdownMenuItem<String?>(
                value: null,
                child: Text(
                  'Sin seleccionar',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            for (final opt in field.options)
              DropdownMenuItem<String?>(
                value: opt.value,
                child: Text(opt.label),
              ),
          ],
          onChanged: onChanged,
          validator: (v) => NoteEditorValidator.validateField(
            field,
            v,
            enforceRequired: enforceRequired,
          ),
        ),
      FieldType.boolean => SwitchListTile(
          key: ValueKey('field_${field.key}'),
          contentPadding: EdgeInsets.zero,
          title: Text(_labelText, style: theme.textTheme.bodyMedium),
          subtitle: _helperText != null
              ? Text(_helperText!, style: theme.textTheme.bodySmall)
              : null,
          value: value == true,
          onChanged: (checked) => onChanged(checked),
        ),
      FieldType.multiselect => FormField<List<String>>(
          key: ValueKey('field_${field.key}'),
          initialValue: value is List
              ? (value as List).map((e) => e.toString()).toList()
              : const <String>[],
          validator: (v) => NoteEditorValidator.validateField(
            field,
            v,
            enforceRequired: enforceRequired,
          ),
          builder: (state) {
            final selected = value is List
                ? (value as List).map((e) => e.toString()).toSet()
                : <String>{};
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_labelText, style: theme.textTheme.labelMedium),
                if (_helperText != null) ...[
                  const SizedBox(height: 2),
                  Text(_helperText!, style: theme.textTheme.bodySmall),
                ],
                const SizedBox(height: AppSpacing.xs),
                Wrap(
                  spacing: AppSpacing.xs,
                  runSpacing: AppSpacing.xxs,
                  children: [
                    for (final opt in field.options)
                      FilterChip(
                        label: Text(opt.label),
                        selected: selected.contains(opt.value),
                        onSelected: (isSelected) {
                          final next = Set<String>.from(selected);
                          if (isSelected) {
                            next.add(opt.value);
                          } else {
                            next.remove(opt.value);
                          }
                          final list = next.toList(growable: false);
                          onChanged(list.isEmpty ? null : list);
                          state.didChange(list);
                        },
                      ),
                  ],
                ),
                if (state.hasError) ...[
                  const SizedBox(height: AppSpacing.xxs),
                  Text(
                    state.errorText!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.error,
                    ),
                  ),
                ],
              ],
            );
          },
        ),
    };
  }
}
