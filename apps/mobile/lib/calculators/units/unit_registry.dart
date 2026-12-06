/// Dimensiones físicas y bioquímicas soportadas por [UnitRegistry].
///
/// Las concentraciones bioquímicas se modelan por analito específico para
/// impedir conversiones erróneas entre sustancias con distinta masa molar.
enum UnitDimension {
  mass('mass'),
  length('length'),
  temperature('temperature'),
  volume('volume'),
  time('time'),
  pressure('pressure'),
  creatinine('creatinine'),
  glucose('glucose'),
  electrolyte('electrolyte'),
  calcium('calcium'),
  bilirubin('bilirubin'),
  cholesterol('cholesterol'),
  hemoglobin('hemoglobin'),
  ureaBun('urea_bun');

  const UnitDimension(this.wireName);

  final String wireName;

  static UnitDimension? tryParse(String? raw) {
    if (raw == null) return null;
    for (final dim in values) {
      if (dim.wireName == raw) return dim;
    }
    return null;
  }
}

/// Especificación de una unidad dentro de una [UnitDimension].
///
/// La conversión hacia la unidad base de la dimensión sigue la forma afín:
/// `base = value * toBaseFactor + toBaseOffset`
/// `value = (base - toBaseOffset) / toBaseFactor`
class UnitSpec {
  const UnitSpec({
    required this.symbol,
    required this.label,
    required this.dimension,
    required this.toBaseFactor,
    this.toBaseOffset = 0.0,
    this.aliases = const [],
  });

  final String symbol;
  final String label;
  final UnitDimension dimension;
  final double toBaseFactor;
  final double toBaseOffset;
  final List<String> aliases;

  double toBase(double value) => value * toBaseFactor + toBaseOffset;

  double fromBase(double baseValue) => (baseValue - toBaseOffset) / toBaseFactor;
}

/// Unidad personalizada inline declarada dentro de un JSON de calculadora.
///
/// Convierte hacia la unidad canónica de la entrada mediante transformación
/// afín: `canonical = value * toCanonicalFactor + toCanonicalOffset`.
class CustomUnitSpec {
  const CustomUnitSpec({
    required this.symbol,
    required this.label,
    required this.toCanonicalFactor,
    this.toCanonicalOffset = 0.0,
  });

  final String symbol;
  final String label;
  final double toCanonicalFactor;
  final double toCanonicalOffset;

  factory CustomUnitSpec.fromJson(Map<String, dynamic> json) {
    final symbol = (json['symbol'] as String? ?? '').trim();
    if (symbol.isEmpty) {
      throw const FormatException('custom_units[].symbol es obligatorio.');
    }
    final label = (json['label'] as String? ?? symbol).trim();
    final factorRaw = json['factor'] ?? json['to_canonical_factor'];
    if (factorRaw is! num || !factorRaw.isFinite || factorRaw == 0) {
      throw FormatException(
        'custom_units[$symbol].factor debe ser un número finito distinto de 0.',
      );
    }
    final offsetRaw = json['offset'] ?? json['to_canonical_offset'] ?? 0.0;
    if (offsetRaw is! num || !offsetRaw.isFinite) {
      throw FormatException(
        'custom_units[$symbol].offset debe ser un número finito.',
      );
    }
    return CustomUnitSpec(
      symbol: symbol,
      label: label.isEmpty ? symbol : label,
      toCanonicalFactor: factorRaw.toDouble(),
      toCanonicalOffset: offsetRaw.toDouble(),
    );
  }

  Map<String, dynamic> toJson() => {
        'symbol': symbol,
        'label': label,
        'factor': toCanonicalFactor,
        if (toCanonicalOffset != 0.0) 'offset': toCanonicalOffset,
      };

  double toCanonical(double value) =>
      value * toCanonicalFactor + toCanonicalOffset;

  double fromCanonical(double canonicalValue) =>
      (canonicalValue - toCanonicalOffset) / toCanonicalFactor;

  @override
  bool operator ==(Object other) =>
      other is CustomUnitSpec &&
      other.symbol == symbol &&
      other.label == label &&
      other.toCanonicalFactor == toCanonicalFactor &&
      other.toCanonicalOffset == toCanonicalOffset;

  @override
  int get hashCode =>
      Object.hash(symbol, label, toCanonicalFactor, toCanonicalOffset);
}

/// Error lanzado cuando se solicita una conversión entre unidades inválidas o
/// incompatibles.
class UnitConversionError implements Exception {
  const UnitConversionError({
    required this.code,
    required this.message,
  });

  final String code;
  final String message;

  @override
  String toString() => 'UnitConversionError(code: $code, message: $message)';
}

/// Registro central de unidades físicas, clínicas y personalizadas.
class UnitRegistry {
  UnitRegistry._();

  static final UnitRegistry instance = UnitRegistry._();

  static final Map<UnitDimension, List<UnitSpec>> _specsByDimension = {
    // Masa (base: kg)
    UnitDimension.mass: const [
      UnitSpec(
        symbol: 'kg',
        label: 'Kilogramos (kg)',
        dimension: UnitDimension.mass,
        toBaseFactor: 1.0,
      ),
      UnitSpec(
        symbol: 'g',
        label: 'Gramos (g)',
        dimension: UnitDimension.mass,
        toBaseFactor: 1e-3,
      ),
      UnitSpec(
        symbol: 'mg',
        label: 'Miligramos (mg)',
        dimension: UnitDimension.mass,
        toBaseFactor: 1e-6,
      ),
      UnitSpec(
        symbol: 'µg',
        label: 'Microgramos (µg)',
        dimension: UnitDimension.mass,
        toBaseFactor: 1e-9,
        aliases: ['ug', 'mcg'],
      ),
      UnitSpec(
        symbol: 'lb',
        label: 'Libras (lb)',
        dimension: UnitDimension.mass,
        toBaseFactor: 0.45359237,
        aliases: ['lbs'],
      ),
      UnitSpec(
        symbol: 'oz',
        label: 'Onzas (oz)',
        dimension: UnitDimension.mass,
        toBaseFactor: 0.028349523125,
      ),
    ],
    // Longitud (base: m)
    UnitDimension.length: const [
      UnitSpec(
        symbol: 'm',
        label: 'Metros (m)',
        dimension: UnitDimension.length,
        toBaseFactor: 1.0,
      ),
      UnitSpec(
        symbol: 'cm',
        label: 'Centímetros (cm)',
        dimension: UnitDimension.length,
        toBaseFactor: 0.01,
      ),
      UnitSpec(
        symbol: 'mm',
        label: 'Milímetros (mm)',
        dimension: UnitDimension.length,
        toBaseFactor: 0.001,
      ),
      UnitSpec(
        symbol: 'in',
        label: 'Pulgadas (in)',
        dimension: UnitDimension.length,
        toBaseFactor: 0.0254,
        aliases: ['pulg'],
      ),
      UnitSpec(
        symbol: 'ft',
        label: 'Pies (ft)',
        dimension: UnitDimension.length,
        toBaseFactor: 0.3048,
      ),
    ],
    // Temperatura (base: °C) — conversión afín exacta
    UnitDimension.temperature: const [
      UnitSpec(
        symbol: '°C',
        label: 'Grados Celsius (°C)',
        dimension: UnitDimension.temperature,
        toBaseFactor: 1.0,
        aliases: ['C', 'degC'],
      ),
      UnitSpec(
        symbol: '°F',
        label: 'Grados Fahrenheit (°F)',
        dimension: UnitDimension.temperature,
        toBaseFactor: 5.0 / 9.0,
        toBaseOffset: -160.0 / 9.0,
        aliases: ['F', 'degF'],
      ),
      UnitSpec(
        symbol: 'K',
        label: 'Kelvin (K)',
        dimension: UnitDimension.temperature,
        toBaseFactor: 1.0,
        toBaseOffset: -273.15,
      ),
    ],
    // Volumen (base: L)
    UnitDimension.volume: const [
      UnitSpec(
        symbol: 'L',
        label: 'Litros (L)',
        dimension: UnitDimension.volume,
        toBaseFactor: 1.0,
        aliases: ['l'],
      ),
      UnitSpec(
        symbol: 'mL',
        label: 'Mililitros (mL)',
        dimension: UnitDimension.volume,
        toBaseFactor: 0.001,
        aliases: ['ml', 'cc'],
      ),
      UnitSpec(
        symbol: 'dL',
        label: 'Decilitros (dL)',
        dimension: UnitDimension.volume,
        toBaseFactor: 0.1,
        aliases: ['dl'],
      ),
      UnitSpec(
        symbol: 'fl_oz',
        label: 'Onzas líquidas (fl oz)',
        dimension: UnitDimension.volume,
        toBaseFactor: 0.0295735295625,
        aliases: ['fl oz'],
      ),
    ],
    // Tiempo (base: s)
    UnitDimension.time: const [
      UnitSpec(
        symbol: 's',
        label: 'Segundos (s)',
        dimension: UnitDimension.time,
        toBaseFactor: 1.0,
        aliases: ['sec', 'seg'],
      ),
      UnitSpec(
        symbol: 'min',
        label: 'Minutos (min)',
        dimension: UnitDimension.time,
        toBaseFactor: 60.0,
      ),
      UnitSpec(
        symbol: 'h',
        label: 'Horas (h)',
        dimension: UnitDimension.time,
        toBaseFactor: 3600.0,
        aliases: ['hr'],
      ),
      UnitSpec(
        symbol: 'd',
        label: 'Días (d)',
        dimension: UnitDimension.time,
        toBaseFactor: 86400.0,
        aliases: ['days', 'dias'],
      ),
      UnitSpec(
        symbol: 'wk',
        label: 'Semanas (sem)',
        dimension: UnitDimension.time,
        toBaseFactor: 604800.0,
        aliases: ['sem', 'weeks'],
      ),
      UnitSpec(
        symbol: 'mo',
        label: 'Meses (30.4375 d)',
        dimension: UnitDimension.time,
        toBaseFactor: 2629800.0,
        aliases: ['meses', 'months'],
      ),
      UnitSpec(
        symbol: 'yr',
        label: 'Años (365.25 d)',
        dimension: UnitDimension.time,
        toBaseFactor: 31557600.0,
        aliases: ['years', 'años', 'anios'],
      ),
    ],
    // Presión (base: mmHg)
    UnitDimension.pressure: const [
      UnitSpec(
        symbol: 'mmHg',
        label: 'Milímetros de mercurio (mmHg)',
        dimension: UnitDimension.pressure,
        toBaseFactor: 1.0,
      ),
      UnitSpec(
        symbol: 'kPa',
        label: 'Kilopascales (kPa)',
        dimension: UnitDimension.pressure,
        toBaseFactor: 7.500616827,
      ),
      UnitSpec(
        symbol: 'cmH2O',
        label: 'Centímetros de agua (cmH2O)',
        dimension: UnitDimension.pressure,
        toBaseFactor: 0.73555924,
      ),
    ],
    // Creatinina (base: mg/dL; 1 mg/dL = 88.42 µmol/L)
    UnitDimension.creatinine: const [
      UnitSpec(
        symbol: 'mg/dL',
        label: 'mg/dL',
        dimension: UnitDimension.creatinine,
        toBaseFactor: 1.0,
      ),
      UnitSpec(
        symbol: 'µmol/L',
        label: 'µmol/L',
        dimension: UnitDimension.creatinine,
        toBaseFactor: 1.0 / 88.42,
        aliases: ['umol/L', 'μmol/L'],
      ),
    ],
    // Glucosa (base: mg/dL; 1 mmol/L = 18.0182 mg/dL)
    UnitDimension.glucose: const [
      UnitSpec(
        symbol: 'mg/dL',
        label: 'mg/dL',
        dimension: UnitDimension.glucose,
        toBaseFactor: 1.0,
      ),
      UnitSpec(
        symbol: 'mmol/L',
        label: 'mmol/L',
        dimension: UnitDimension.glucose,
        toBaseFactor: 18.0182,
      ),
    ],
    // Electrolitos monovalentes Na+, K+, Cl-, HCO3- (base: mEq/L; 1:1 con mmol/L)
    UnitDimension.electrolyte: const [
      UnitSpec(
        symbol: 'mEq/L',
        label: 'mEq/L',
        dimension: UnitDimension.electrolyte,
        toBaseFactor: 1.0,
      ),
      UnitSpec(
        symbol: 'mmol/L',
        label: 'mmol/L',
        dimension: UnitDimension.electrolyte,
        toBaseFactor: 1.0,
      ),
    ],
    // Calcio total (base: mg/dL; 1 mmol/L = 4.008 mg/dL)
    UnitDimension.calcium: const [
      UnitSpec(
        symbol: 'mg/dL',
        label: 'mg/dL',
        dimension: UnitDimension.calcium,
        toBaseFactor: 1.0,
      ),
      UnitSpec(
        symbol: 'mmol/L',
        label: 'mmol/L',
        dimension: UnitDimension.calcium,
        toBaseFactor: 4.008,
      ),
    ],
    // Bilirrubina (base: mg/dL; 1 mg/dL = 17.104 µmol/L)
    UnitDimension.bilirubin: const [
      UnitSpec(
        symbol: 'mg/dL',
        label: 'mg/dL',
        dimension: UnitDimension.bilirubin,
        toBaseFactor: 1.0,
      ),
      UnitSpec(
        symbol: 'µmol/L',
        label: 'µmol/L',
        dimension: UnitDimension.bilirubin,
        toBaseFactor: 1.0 / 17.104,
        aliases: ['umol/L', 'μmol/L'],
      ),
    ],
    // Colesterol (base: mg/dL; 1 mmol/L = 38.67 mg/dL)
    UnitDimension.cholesterol: const [
      UnitSpec(
        symbol: 'mg/dL',
        label: 'mg/dL',
        dimension: UnitDimension.cholesterol,
        toBaseFactor: 1.0,
      ),
      UnitSpec(
        symbol: 'mmol/L',
        label: 'mmol/L',
        dimension: UnitDimension.cholesterol,
        toBaseFactor: 38.67,
      ),
    ],
    // Hemoglobina (base: g/dL; 1 g/dL = 10 g/L = 0.6206 mmol/L)
    UnitDimension.hemoglobin: const [
      UnitSpec(
        symbol: 'g/dL',
        label: 'g/dL',
        dimension: UnitDimension.hemoglobin,
        toBaseFactor: 1.0,
      ),
      UnitSpec(
        symbol: 'g/L',
        label: 'g/L',
        dimension: UnitDimension.hemoglobin,
        toBaseFactor: 0.1,
      ),
      UnitSpec(
        symbol: 'mmol/L',
        label: 'mmol/L',
        dimension: UnitDimension.hemoglobin,
        toBaseFactor: 1.0 / 0.6206,
      ),
    ],
    // BUN / Urea (base: mg/dL de BUN; 1 mmol/L de urea = 2.801 mg/dL de BUN)
    UnitDimension.ureaBun: const [
      UnitSpec(
        symbol: 'mg/dL',
        label: 'mg/dL (BUN)',
        dimension: UnitDimension.ureaBun,
        toBaseFactor: 1.0,
      ),
      UnitSpec(
        symbol: 'mmol/L',
        label: 'mmol/L (urea)',
        dimension: UnitDimension.ureaBun,
        toBaseFactor: 2.801,
      ),
    ],
  };

  /// Lista inmutable de unidades disponibles para una [UnitDimension].
  List<UnitSpec> unitsFor(UnitDimension dimension) =>
      List.unmodifiable(_specsByDimension[dimension] ?? const []);

  /// Busca una unidad por símbolo exacto o alias dentro de [dimension].
  UnitSpec? resolve(UnitDimension dimension, String symbol) {
    final normalized = symbol.trim();
    final specs = _specsByDimension[dimension];
    if (specs == null) return null;
    for (final spec in specs) {
      if (spec.symbol == normalized || spec.aliases.contains(normalized)) {
        return spec;
      }
    }
    return null;
  }

  /// Indica si [symbol] pertenece a [dimension].
  bool isSupported(UnitDimension dimension, String symbol) =>
      resolve(dimension, symbol) != null;

  /// Convierte [value] entre dos unidades de la misma [dimension].
  double convert(
    double value, {
    required UnitDimension dimension,
    required String from,
    required String to,
  }) {
    if (!value.isFinite) {
      throw const UnitConversionError(
        code: 'non_finite_value',
        message: 'No se puede convertir un valor numérico no finito.',
      );
    }

    final fromSpec = resolve(dimension, from);
    if (fromSpec == null) {
      throw UnitConversionError(
        code: 'unknown_unit',
        message:
            'Unidad origen "$from" no pertenece a la dimensión "${dimension.wireName}".',
      );
    }
    final toSpec = resolve(dimension, to);
    if (toSpec == null) {
      throw UnitConversionError(
        code: 'unknown_unit',
        message:
            'Unidad destino "$to" no pertenece a la dimensión "${dimension.wireName}".',
      );
    }

    if (fromSpec.symbol == toSpec.symbol) {
      return value;
    }

    final base = fromSpec.toBase(value);
    final converted = toSpec.fromBase(base);
    if (!converted.isFinite) {
      throw const UnitConversionError(
        code: 'non_finite_result',
        message: 'La conversión produjo un valor no finito.',
      );
    }
    return converted;
  }

  /// Convierte [value] usando unidades personalizadas inline relativas a
  /// [canonicalUnit].
  double convertCustom(
    double value, {
    required String canonicalUnit,
    required List<CustomUnitSpec> customUnits,
    required String from,
    required String to,
  }) {
    if (!value.isFinite) {
      throw const UnitConversionError(
        code: 'non_finite_value',
        message: 'No se puede convertir un valor numérico no finito.',
      );
    }

    final fromNorm = from.trim();
    final toNorm = to.trim();
    final canonNorm = canonicalUnit.trim();

    if (fromNorm == toNorm) {
      if (fromNorm != canonNorm &&
          !customUnits.any((u) => u.symbol == fromNorm)) {
        throw UnitConversionError(
          code: 'unknown_custom_unit',
          message: 'Unidad personalizada "$fromNorm" no declarada.',
        );
      }
      return value;
    }

    double toCanonical(double v, String unit) {
      if (unit == canonNorm) return v;
      for (final spec in customUnits) {
        if (spec.symbol == unit) return spec.toCanonical(v);
      }
      throw UnitConversionError(
        code: 'unknown_custom_unit',
        message: 'Unidad personalizada origen "$unit" no declarada.',
      );
    }

    double fromCanonical(double canon, String unit) {
      if (unit == canonNorm) return canon;
      for (final spec in customUnits) {
        if (spec.symbol == unit) return spec.fromCanonical(canon);
      }
      throw UnitConversionError(
        code: 'unknown_custom_unit',
        message: 'Unidad personalizada destino "$unit" no declarada.',
      );
    }

    final canon = toCanonical(value, fromNorm);
    final result = fromCanonical(canon, toNorm);
    if (!result.isFinite) {
      throw const UnitConversionError(
        code: 'non_finite_result',
        message: 'La conversión personalizada produjo un valor no finito.',
      );
    }
    return result;
  }
}
