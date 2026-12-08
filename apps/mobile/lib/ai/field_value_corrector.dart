/// Tipo de validación soportado por [FieldValidators] y [FieldValueCorrector] (#81).
///
/// Implementado en Dart puro para ejecutarse sin modelos en Android, iOS y PWA.
enum CorrectorFieldKind {
  text,
  integer,
  decimal,
  date,
  enumeration,
  identifierMod11,
}

/// Resultado de validar un valor contra su tipo y restricciones.
class FieldValidationResult {
  const FieldValidationResult.valid()
      : isValid = true,
        reason = null;

  const FieldValidationResult.invalid(this.reason) : isValid = false;

  final bool isValid;
  final String? reason;
}

/// Resultado de intentar normalizar/corregir un valor de campo.
class FieldCorrectionResult {
  const FieldCorrectionResult({
    required this.original,
    required this.value,
    required this.modified,
    required this.validation,
    this.digitInvariantDiscarded = false,
    this.repairedOcrTypo = false,
  });

  final String original;
  final String value;
  final bool modified;
  final FieldValidationResult validation;

  /// `true` si una corrección propuesta alteraba la secuencia de dígitos y se descartó.
  final bool digitInvariantDiscarded;

  /// `true` si se aplicó reparación tipográfica OCR (`O/0`, `l/1`, `S/5`) sobre un valor inválido.
  final bool repairedOcrTypo;
}

/// Validadores deterministas por tipo (#81).
class FieldValidators {
  const FieldValidators._();

  static final RegExp _nonDigit = RegExp(r'[^0-9]');
  static final RegExp _intRe = RegExp(r'^-?\d+$');
  static final RegExp _decRe = RegExp(r'^-?\d+(?:\.\d+)?$');
  static final RegExp _isoDateRe = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');
  static final RegExp _dmyDateRe = RegExp(r'^(\d{1,2})[/\-](\d{1,2})[/\-](\d{4})$');

  /// Extrae la secuencia exacta de dígitos ASCII (`0-9`) de un texto.
  static String extractDigits(String input) => input.replaceAll(_nonDigit, '');

  static FieldValidationResult validateInteger(
    String value, {
    int? min,
    int? max,
  }) {
    final trimmed = value.trim();
    if (!_intRe.hasMatch(trimmed)) {
      return const FieldValidationResult.invalid('No es un entero válido');
    }
    final parsed = int.tryParse(trimmed);
    if (parsed == null) {
      return const FieldValidationResult.invalid('Entero fuera de rango');
    }
    if (min != null && parsed < min) {
      return FieldValidationResult.invalid('Valor menor al mínimo ($min)');
    }
    if (max != null && parsed > max) {
      return FieldValidationResult.invalid('Valor mayor al máximo ($max)');
    }
    return const FieldValidationResult.valid();
  }

  static FieldValidationResult validateDecimal(
    String value, {
    double? min,
    double? max,
  }) {
    final trimmed = value.trim();
    if (!_decRe.hasMatch(trimmed)) {
      return const FieldValidationResult.invalid('No es un decimal válido');
    }
    final parsed = double.tryParse(trimmed);
    if (parsed == null || parsed.isNaN || parsed.isInfinite) {
      return const FieldValidationResult.invalid('Decimal inválido');
    }
    if (min != null && parsed < min) {
      return FieldValidationResult.invalid('Valor menor al mínimo ($min)');
    }
    if (max != null && parsed > max) {
      return FieldValidationResult.invalid('Valor mayor al máximo ($max)');
    }
    return const FieldValidationResult.valid();
  }

  /// Valida fechas calendario reales (`YYYY-MM-DD`, `DD/MM/YYYY` o `DD-MM-YYYY`).
  /// Rechaza fechas imposibles como `31/02/2026`.
  static FieldValidationResult validateDate(String value) {
    final trimmed = value.trim();
    int year;
    int month;
    int day;

    final iso = _isoDateRe.firstMatch(trimmed);
    if (iso != null) {
      year = int.parse(iso.group(1)!);
      month = int.parse(iso.group(2)!);
      day = int.parse(iso.group(3)!);
    } else {
      final dmy = _dmyDateRe.firstMatch(trimmed);
      if (dmy == null) {
        return const FieldValidationResult.invalid('Formato de fecha inválido');
      }
      day = int.parse(dmy.group(1)!);
      month = int.parse(dmy.group(2)!);
      year = int.parse(dmy.group(3)!);
    }

    if (year < 1900 || year > 2100 || month < 1 || month > 12 || day < 1 || day > 31) {
      return const FieldValidationResult.invalid('Fecha fuera de rango');
    }
    final dt = DateTime.utc(year, month, day);
    if (dt.year != year || dt.month != month || dt.day != day) {
      return const FieldValidationResult.invalid('Fecha calendario imposible');
    }
    return const FieldValidationResult.valid();
  }

  static FieldValidationResult validateEnum(
    String value,
    List<String> allowedValues,
  ) {
    if (allowedValues.contains(value)) {
      return const FieldValidationResult.valid();
    }
    return const FieldValidationResult.invalid('Valor fuera de catálogo');
  }

  /// Valida un identificador con dígito verificador módulo 11 (`NNNNNNNN-DV`, DV ∈ `0-9, K`).
  static FieldValidationResult validateModulo11Id(String value) {
    final clean = value.trim().toUpperCase().replaceAll('.', '').replaceAll(' ', '');
    final parts = clean.split('-');
    if (parts.length != 2) {
      return const FieldValidationResult.invalid('Formato módulo 11 esperado: cuerpo-DV');
    }
    final body = parts[0];
    final dv = parts[1];
    if (body.length < 4 || !RegExp(r'^\d+$').hasMatch(body) || dv.length != 1) {
      return const FieldValidationResult.invalid('Cuerpo o DV inválido');
    }
    final expected = computeModulo11CheckDigit(body);
    if (dv != expected) {
      return const FieldValidationResult.invalid('Checksum módulo 11 inválido');
    }
    return const FieldValidationResult.valid();
  }

  /// Calcula el dígito verificador módulo 11 estándar (pesos 2..7 de derecha a izquierda).
  static String computeModulo11CheckDigit(String digits) {
    var sum = 0;
    var factor = 2;
    for (var i = digits.length - 1; i >= 0; i--) {
      final d = digits.codeUnitAt(i) - 48;
      sum += d * factor;
      factor = factor == 7 ? 2 : factor + 1;
    }
    final rem = 11 - (sum % 11);
    if (rem == 11) return '0';
    if (rem == 10) return 'K';
    return '$rem';
  }
}

/// Corrector determinista para el mapeo de campos (heurístico o semántico, #81).
///
/// Reglas duras:
/// 1. Un valor que ya es válido nunca se modifica.
/// 2. Invariante de dígitos: `digits(before) == digits(after)`. Si una
///    normalización altera la secuencia de dígitos, se descarta.
/// 3. Confusiones tipográficas OCR (`0/O`, `1/l`, `5/S`) solo se aplican cuando
///    el valor no valida, el tipo es numérico y [allowOcrTypoRepair] está activo.
class FieldValueCorrector {
  const FieldValueCorrector();

  static const Map<String, String> _unitLexicon = {
    'mmhg': 'mmHg',
    'mg/dl': 'mg/dL',
    'g/dl': 'g/dL',
    'meq/l': 'mEq/L',
    'mmol/l': 'mmol/L',
    'ui/l': 'UI/L',
    'lpm': 'lpm',
    'rpm': 'rpm',
    'kg': 'kg',
    'cm': 'cm',
  };

  FieldCorrectionResult correct(
    String raw, {
    required CorrectorFieldKind kind,
    double? min,
    double? max,
    List<String> allowedValues = const [],
    bool allowOcrTypoRepair = false,
  }) {
    // Regla 1: si el valor ya es válido exactamente como viene, nunca se modifica.
    final initialValidation = _validate(
      raw,
      kind: kind,
      min: min,
      max: max,
      allowedValues: allowedValues,
    );
    if (initialValidation.isValid && _isAlreadyClean(raw, kind)) {
      return FieldCorrectionResult(
        original: raw,
        value: raw,
        modified: false,
        validation: initialValidation,
      );
    }

    var candidate = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    var repairedTypo = false;

    switch (kind) {
      case CorrectorFieldKind.integer:
      case CorrectorFieldKind.decimal:
        candidate = candidate.replaceAll(',', '.');
        var v = _validate(candidate, kind: kind, min: min, max: max);
        if (!v.isValid && allowOcrTypoRepair) {
          final repaired = _repairNumericOcrTypos(candidate);
          final repairedVal = _validate(repaired, kind: kind, min: min, max: max);
          if (repairedVal.isValid) {
            return FieldCorrectionResult(
              original: raw,
              value: repaired,
              modified: repaired != raw,
              validation: repairedVal,
              repairedOcrTypo: true,
            );
          }
        }
        break;

      case CorrectorFieldKind.enumeration:
        final matched = _matchEnumCaseInsensitive(candidate, allowedValues);
        if (matched != null) {
          candidate = matched;
        }
        break;

      case CorrectorFieldKind.text:
        candidate = _normalizeClinicalUnits(candidate);
        break;

      case CorrectorFieldKind.date:
        candidate = candidate.replaceAll(' ', '');
        break;

      case CorrectorFieldKind.identifierMod11:
        candidate = candidate.toUpperCase().replaceAll('.', '').replaceAll(' ', '');
        break;
    }

    // Regla 2 (invariante dura): digits(before) == digits(after).
    if (!repairedTypo &&
        FieldValidators.extractDigits(raw) !=
            FieldValidators.extractDigits(candidate)) {
      return FieldCorrectionResult(
        original: raw,
        value: raw,
        modified: false,
        validation: initialValidation,
        digitInvariantDiscarded: true,
      );
    }

    final finalValidation = _validate(
      candidate,
      kind: kind,
      min: min,
      max: max,
      allowedValues: allowedValues,
    );

    // Si después de normalizar sigue inválido y antes era válido, conservar original.
    if (!finalValidation.isValid && initialValidation.isValid) {
      return FieldCorrectionResult(
        original: raw,
        value: raw,
        modified: false,
        validation: initialValidation,
      );
    }

    return FieldCorrectionResult(
      original: raw,
      value: candidate,
      modified: candidate != raw,
      validation: finalValidation,
    );
  }

  /// Protege cualquier corrector externo aplicando la invariante dura de dígitos.
  FieldCorrectionResult guardDigitInvariant(
    String before,
    String proposedAfter, {
    required CorrectorFieldKind kind,
    double? min,
    double? max,
    List<String> allowedValues = const [],
  }) {
    if (FieldValidators.extractDigits(before) !=
        FieldValidators.extractDigits(proposedAfter)) {
      return FieldCorrectionResult(
        original: before,
        value: before,
        modified: false,
        validation: _validate(
          before,
          kind: kind,
          min: min,
          max: max,
          allowedValues: allowedValues,
        ),
        digitInvariantDiscarded: true,
      );
    }
    return FieldCorrectionResult(
      original: before,
      value: proposedAfter,
      modified: proposedAfter != before,
      validation: _validate(
        proposedAfter,
        kind: kind,
        min: min,
        max: max,
        allowedValues: allowedValues,
      ),
    );
  }

  bool _isAlreadyClean(String raw, CorrectorFieldKind kind) {
    if (raw != raw.trim()) return false;
    if (kind == CorrectorFieldKind.text) {
      return !RegExp(r'\s{2,}').hasMatch(raw) &&
          _normalizeClinicalUnits(raw) == raw;
    }
    return true;
  }

  String _repairNumericOcrTypos(String input) {
    return input
        .replaceAll('O', '0')
        .replaceAll('o', '0')
        .replaceAll('l', '1')
        .replaceAll('I', '1')
        .replaceAll('S', '5')
        .replaceAll('s', '5');
  }

  String? _matchEnumCaseInsensitive(String value, List<String> allowedValues) {
    final norm = _stripAccents(value.toLowerCase());
    for (final option in allowedValues) {
      if (_stripAccents(option.toLowerCase()) == norm) {
        return option;
      }
    }
    return null;
  }

  String _normalizeClinicalUnits(String input) {
    return input.replaceAllMapped(
      RegExp(r'\b(mmhg|mg/dl|g/dl|meq/l|mmol/l|ui/l|lpm|rpm|kg|cm)\b',
          caseSensitive: false),
      (m) => _unitLexicon[m.group(0)!.toLowerCase()] ?? m.group(0)!,
    );
  }

  String _stripAccents(String s) {
    return s
        .replaceAll('á', 'a')
        .replaceAll('é', 'e')
        .replaceAll('í', 'i')
        .replaceAll('ó', 'o')
        .replaceAll('ú', 'u')
        .replaceAll('ü', 'u')
        .replaceAll('ñ', 'n');
  }

  FieldValidationResult _validate(
    String value, {
    required CorrectorFieldKind kind,
    double? min,
    double? max,
    List<String> allowedValues = const [],
  }) {
    return switch (kind) {
      CorrectorFieldKind.text => const FieldValidationResult.valid(),
      CorrectorFieldKind.integer => FieldValidators.validateInteger(
          value,
          min: min?.round(),
          max: max?.round(),
        ),
      CorrectorFieldKind.decimal => FieldValidators.validateDecimal(
          value,
          min: min,
          max: max,
        ),
      CorrectorFieldKind.date => FieldValidators.validateDate(value),
      CorrectorFieldKind.enumeration =>
        FieldValidators.validateEnum(value, allowedValues),
      CorrectorFieldKind.identifierMod11 =>
        FieldValidators.validateModulo11Id(value),
    };
  }
}
