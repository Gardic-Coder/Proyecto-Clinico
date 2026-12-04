import '../../templates/models/field_definition.dart';
import '../../templates/models/field_type.dart';
import '../../templates/models/template_models.dart';

/// Resumen de completitud de campos obligatorios de una plantilla.
class RequiredFieldsProgress {
  const RequiredFieldsProgress({
    required this.total,
    required this.filled,
  });

  final int total;
  final int filled;

  int get missing => total - filled;
  bool get isComplete => missing <= 0;
}

/// Validador centralizado para todos los [FieldType] del editor de notas (#20).
class NoteEditorValidator {
  const NoteEditorValidator._();

  static const String titleErrorKey = '__title__';

  static String? validateTitle(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return 'Ingresa un título para identificar la nota';
    }
    return null;
  }

  /// Valida un campo concreto según su [FieldDefinition].
  ///
  /// - [rawText] se utiliza para campos `text`, `multiline` y `number` cuando se
  ///   dispone del texto crudo del `TextEditingController`.
  /// - [enforceRequired] debe ser `true` al finalizar una nota y `false` en
  ///   borradores (sin embargo, formatos inválidos como números mal escritos o
  ///   patrones RegExp incumplidos se validan siempre).
  static String? validateField(
    FieldDefinition field,
    Object? value, {
    String? rawText,
    required bool enforceRequired,
  }) {
    return switch (field.type) {
      FieldType.text || FieldType.multiline => _validateText(
          field,
          rawText ?? value?.toString(),
          enforceRequired: enforceRequired,
        ),
      FieldType.number => _validateNumber(
          field,
          rawText ?? (value == null ? '' : value.toString()),
          enforceRequired: enforceRequired,
        ),
      FieldType.date || FieldType.datetime => _validateDate(
          field,
          value?.toString(),
          enforceRequired: enforceRequired,
        ),
      FieldType.select => _validateSelect(
          field,
          value?.toString(),
          enforceRequired: enforceRequired,
        ),
      FieldType.boolean => null,
      FieldType.multiselect => _validateMultiselect(
          field,
          value,
          enforceRequired: enforceRequired,
        ),
    };
  }

  /// Indica si un campo tiene un valor presente (no vacío).
  static bool isFieldFilled(
    FieldDefinition field,
    Object? value, {
    String? rawText,
  }) {
    return switch (field.type) {
      FieldType.text || FieldType.multiline =>
        (rawText ?? value?.toString() ?? '').trim().isNotEmpty,
      FieldType.number =>
        (rawText ?? (value == null ? '' : value.toString())).trim().isNotEmpty,
      FieldType.date || FieldType.datetime =>
        (value?.toString() ?? '').trim().isNotEmpty,
      FieldType.select =>
        (value?.toString() ?? '').trim().isNotEmpty &&
            field.options.any((o) => o.value == value?.toString()),
      FieldType.boolean => value is bool,
      FieldType.multiselect => value is List && value.isNotEmpty,
    };
  }

  /// Calcula cuántos campos obligatorios tiene [version] y cuántos están llenos.
  static RequiredFieldsProgress countRequiredProgress(
    TemplateVersion version,
    Map<String, Object?> values, {
    Map<String, String> rawTexts = const {},
  }) {
    var total = 0;
    var filled = 0;
    for (final field in version.orderedFields) {
      if (!field.required) continue;
      total++;
      if (isFieldFilled(
        field,
        values[field.key],
        rawText: rawTexts[field.key],
      )) {
        filled++;
      }
    }
    return RequiredFieldsProgress(total: total, filled: filled);
  }

  /// Valida el título y todos los campos de [version], devolviendo un mapa
  /// `{key: mensaje}` (usa [titleErrorKey] para el título).
  static Map<String, String> validateAll(
    TemplateVersion version, {
    required String title,
    required Map<String, Object?> values,
    Map<String, String> rawTexts = const {},
    required bool enforceRequired,
  }) {
    final errors = <String, String>{};
    final titleErr = validateTitle(title);
    if (titleErr != null) {
      errors[titleErrorKey] = titleErr;
    }

    for (final field in version.orderedFields) {
      final err = validateField(
        field,
        values[field.key],
        rawText: rawTexts[field.key],
        enforceRequired: enforceRequired,
      );
      if (err != null) {
        errors[field.key] = err;
      }
    }
    return errors;
  }

  static String? _validateText(
    FieldDefinition field,
    String? raw, {
    required bool enforceRequired,
  }) {
    final text = raw?.trim() ?? '';
    if (text.isEmpty) {
      return (enforceRequired && field.required)
          ? 'Campo obligatorio para finalizar'
          : null;
    }
    final val = field.validation;
    if (val != null) {
      if (val.maxLength != null && text.length > val.maxLength!) {
        return 'Máximo ${val.maxLength} caracteres';
      }
      if (val.pattern != null && val.pattern!.isNotEmpty) {
        try {
          final regex = RegExp(val.pattern!);
          if (!regex.hasMatch(text)) {
            return 'El formato no coincide con el patrón esperado';
          }
        } catch (_) {
          // Si la plantilla tiene una expresión regular mal formada, no bloquea.
        }
      }
    }
    return null;
  }

  static String? _validateNumber(
    FieldDefinition field,
    String? raw, {
    required bool enforceRequired,
  }) {
    final text = (raw ?? '').trim().replaceAll(',', '.');
    if (text.isEmpty) {
      return (enforceRequired && field.required)
          ? 'Campo obligatorio para finalizar'
          : null;
    }
    final parsed = num.tryParse(text);
    if (parsed == null || !parsed.isFinite) {
      return 'Ingresa un número válido';
    }
    final val = field.validation;
    if (val != null) {
      if (val.integer && parsed != parsed.roundToDouble()) {
        return 'Debe ser un número entero';
      }
      if (val.min != null && parsed < val.min!) {
        return 'Mínimo ${_formatBound(val.min!)}';
      }
      if (val.max != null && parsed > val.max!) {
        return 'Máximo ${_formatBound(val.max!)}';
      }
    }
    return null;
  }

  static String? _validateDate(
    FieldDefinition field,
    String? raw, {
    required bool enforceRequired,
  }) {
    final text = raw?.trim() ?? '';
    if (text.isEmpty) {
      return (enforceRequired && field.required)
          ? 'Campo obligatorio para finalizar'
          : null;
    }
    if (DateTime.tryParse(text) == null) {
      return 'Fecha inválida';
    }
    return null;
  }

  static String? _validateSelect(
    FieldDefinition field,
    String? raw, {
    required bool enforceRequired,
  }) {
    final text = raw?.trim() ?? '';
    if (text.isEmpty) {
      return (enforceRequired && field.required)
          ? 'Campo obligatorio para finalizar'
          : null;
    }
    if (!field.options.any((o) => o.value == text)) {
      return 'Selecciona una opción válida';
    }
    return null;
  }

  static String? _validateMultiselect(
    FieldDefinition field,
    Object? raw, {
    required bool enforceRequired,
  }) {
    final list = raw is List ? raw : const [];
    if (list.isEmpty) {
      return (enforceRequired && field.required)
          ? 'Selecciona al menos una opción'
          : null;
    }
    return null;
  }

  static String _formatBound(double value) {
    return value == value.roundToDouble()
        ? value.toInt().toString()
        : value.toString();
  }
}
