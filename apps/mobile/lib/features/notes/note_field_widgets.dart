import 'package:flutter/material.dart';

import '../../design_system/design_system.dart';
import '../../templates/models/field_definition.dart';
import '../../templates/models/field_type.dart';
import '../../templates/models/note_models.dart';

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
      child: Text(
        isFinalized ? 'Finalizada' : 'Borrador',
        style: theme.textTheme.labelSmall?.copyWith(
          color: fg,
          fontWeight: FontWeight.w600,
        ),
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

  String? _validateText(String? raw) {
    final text = raw?.trim() ?? '';
    if (enforceRequired && field.required && text.isEmpty) {
      return 'Campo obligatorio para finalizar';
    }
    final maxLen = field.validation?.maxLength;
    if (maxLen != null && text.length > maxLen) {
      return 'Máximo $maxLen caracteres';
    }
    return null;
  }

  String? _validateNumber(String? raw) {
    final text = (raw ?? '').trim().replaceAll(',', '.');
    if (text.isEmpty) {
      return (enforceRequired && field.required)
          ? 'Campo obligatorio para finalizar'
          : null;
    }
    final parsed = num.tryParse(text);
    if (parsed == null) {
      return 'Ingresa un número válido';
    }
    final val = field.validation;
    if (val != null) {
      if (val.integer && parsed != parsed.roundToDouble()) {
        return 'Debe ser un número entero';
      }
      if (val.min != null && parsed < val.min!) {
        return 'Mínimo ${val.min}';
      }
      if (val.max != null && parsed > val.max!) {
        return 'Máximo ${val.max}';
      }
    }
    return null;
  }

  Future<void> _pickDate(BuildContext context, {required bool withTime}) async {
    final now = DateTime.now();
    final initial = (value is String ? DateTime.tryParse(value as String) : null) ?? now;
    final pickedDate = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(1900),
      lastDate: DateTime(2100),
    );
    if (pickedDate == null || !context.mounted) return;

    if (!withTime) {
      final y = pickedDate.year.toString().padLeft(4, '0');
      final m = pickedDate.month.toString().padLeft(2, '0');
      final d = pickedDate.day.toString().padLeft(2, '0');
      onChanged('$y-$m-$d');
      return;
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
    onChanged(combined.toIso8601String());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return switch (field.type) {
      FieldType.text => TextFormField(
          key: ValueKey('field_${field.key}'),
          controller: textController,
          decoration: InputDecoration(
            labelText: _labelText,
            hintText: field.placeholder,
            suffixText: field.unit,
          ),
          maxLength: field.validation?.maxLength,
          onChanged: (v) => onChanged(v.trim().isEmpty ? null : v),
          validator: _validateText,
        ),
      FieldType.multiline => TextFormField(
          key: ValueKey('field_${field.key}'),
          controller: textController,
          minLines: 3,
          maxLines: 6,
          keyboardType: TextInputType.multiline,
          decoration: InputDecoration(
            labelText: _labelText,
            hintText: field.placeholder,
            alignLabelWithHint: true,
          ),
          maxLength: field.validation?.maxLength,
          onChanged: (v) => onChanged(v.trim().isEmpty ? null : v),
          validator: _validateText,
        ),
      FieldType.number => TextFormField(
          key: ValueKey('field_${field.key}'),
          controller: textController,
          keyboardType: const TextInputType.numberWithOptions(
            decimal: true,
            signed: false,
          ),
          decoration: InputDecoration(
            labelText: _labelText,
            hintText: field.placeholder,
            suffixText: field.unit,
          ),
          onChanged: (v) {
            final normalized = v.trim().replaceAll(',', '.');
            if (normalized.isEmpty) {
              onChanged(null);
              return;
            }
            final parsed = num.tryParse(normalized);
            if (parsed != null) {
              onChanged(
                field.validation?.integer == true ? parsed.toInt() : parsed,
              );
            }
          },
          validator: _validateNumber,
        ),
      FieldType.date || FieldType.datetime => FormField<String>(
          key: ValueKey('field_${field.key}'),
          initialValue: value?.toString(),
          validator: (v) {
            if (enforceRequired &&
                field.required &&
                (v == null || v.trim().isEmpty)) {
              return 'Campo obligatorio para finalizar';
            }
            return null;
          },
          builder: (state) {
            final current = value?.toString() ?? '';
            return InkWell(
              onTap: () async {
                await _pickDate(
                  context,
                  withTime: field.type == FieldType.datetime,
                );
                state.didChange(value?.toString());
              },
              borderRadius: AppRadius.smAll,
              child: InputDecorator(
                decoration: InputDecoration(
                  labelText: _labelText,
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
                      : const Icon(Icons.calendar_today_outlined, size: 18),
                ),
                child: Text(
                  current.isEmpty
                      ? (field.placeholder ?? 'Seleccionar fecha')
                      : current,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: current.isEmpty
                        ? scheme.onSurfaceVariant
                        : scheme.onSurface,
                  ),
                ),
              ),
            );
          },
        ),
      FieldType.select => DropdownButtonFormField<String>(
          key: ValueKey('field_${field.key}'),
          initialValue: field.options.any((o) => o.value == value?.toString())
              ? value?.toString()
              : null,
          decoration: InputDecoration(
            labelText: _labelText,
            hintText: field.placeholder ?? 'Seleccionar opción',
          ),
          items: [
            for (final opt in field.options)
              DropdownMenuItem<String>(
                value: opt.value,
                child: Text(opt.label),
              ),
          ],
          onChanged: onChanged,
          validator: (v) {
            if (enforceRequired &&
                field.required &&
                (v == null || v.isEmpty)) {
              return 'Campo obligatorio para finalizar';
            }
            return null;
          },
        ),
      FieldType.boolean => SwitchListTile(
          key: ValueKey('field_${field.key}'),
          contentPadding: EdgeInsets.zero,
          title: Text(_labelText, style: theme.textTheme.bodyMedium),
          subtitle: field.description != null
              ? Text(field.description!, style: theme.textTheme.bodySmall)
              : null,
          value: value == true,
          onChanged: (checked) => onChanged(checked),
        ),
      FieldType.multiselect => FormField<List<String>>(
          key: ValueKey('field_${field.key}'),
          initialValue: value is List
              ? (value as List).map((e) => e.toString()).toList()
              : const <String>[],
          validator: (v) {
            if (enforceRequired && field.required && (v == null || v.isEmpty)) {
              return 'Selecciona al menos una opción';
            }
            return null;
          },
          builder: (state) {
            final selected = value is List
                ? (value as List).map((e) => e.toString()).toSet()
                : <String>{};
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_labelText, style: theme.textTheme.labelMedium),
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
