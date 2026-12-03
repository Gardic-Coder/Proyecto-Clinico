import 'dart:math' as math;

/// Modos de redondeo deterministas para resultados clínicos y matemáticos.
enum RoundingMode {
  /// Redondeo aritmético estándar (mitades hacia afuera de cero: `2.5 -> 3`, `-2.5 -> -3`).
  halfUp('half_up'),

  /// Redondeo bancario / IEEE (mitades al dígito par más cercano: `2.5 -> 2`, `3.5 -> 4`).
  halfEven('half_even'),

  /// Siempre hacia menos infinito (`2.9 -> 2`, `-2.1 -> -3`).
  floor('floor'),

  /// Siempre hacia más infinito (`2.1 -> 3`, `-2.9 -> -2`).
  ceil('ceil'),

  /// Truncado hacia cero (`2.9 -> 2`, `-2.9 -> -2`).
  truncate('truncate');

  const RoundingMode(this.wireName);

  final String wireName;

  static RoundingMode? tryParse(String? raw) {
    if (raw == null) return null;
    for (final mode in values) {
      if (mode.wireName == raw) return mode;
    }
    return null;
  }
}

/// Resultado de aplicar [RoundingPolicy] a un valor numérico.
class RoundingResult {
  const RoundingResult({
    required this.rawValue,
    required this.roundedValue,
    required this.formatted,
  });

  final double rawValue;
  final double roundedValue;
  final String formatted;

  @override
  bool operator ==(Object other) =>
      other is RoundingResult &&
      other.rawValue == rawValue &&
      other.roundedValue == roundedValue &&
      other.formatted == formatted;

  @override
  int get hashCode => Object.hash(rawValue, roundedValue, formatted);

  @override
  String toString() =>
      'RoundingResult(raw: $rawValue, rounded: $roundedValue, formatted: "$formatted")';
}

/// Política determinista de redondeo y formateo decimal.
///
/// Compensa artefactos binarios de punto flotante IEEE-754 (por ejemplo,
/// `1.005 * 100 == 100.49999999999999`) y normaliza `-0.0` a `0.0`.
class RoundingPolicy {
  const RoundingPolicy({
    this.decimals = 2,
    this.mode = RoundingMode.halfUp,
    this.stripTrailingZeros = false,
  }) : assert(
          decimals >= minDecimals && decimals <= maxDecimals,
          'decimals debe estar entre $minDecimals y $maxDecimals',
        );

  static const int minDecimals = 0;
  static const int maxDecimals = 6;

  /// Tolerancia para absorber ruido de representación binaria IEEE-754.
  static const double _epsilon = 1e-11;

  final int decimals;
  final RoundingMode mode;
  final bool stripTrailingZeros;

  factory RoundingPolicy.fromJson(Map<String, dynamic> json) {
    final rawDecimals = json['decimals'];
    final decimals = rawDecimals is int
        ? rawDecimals
        : (rawDecimals is num ? rawDecimals.toInt() : 2);
    if (decimals < minDecimals || decimals > maxDecimals) {
      throw FormatException(
        'rounding.decimals fuera de rango ($minDecimals..$maxDecimals): $decimals',
      );
    }

    final rawMode = json['mode'] as String?;
    final mode =
        rawMode == null ? RoundingMode.halfUp : RoundingMode.tryParse(rawMode);
    if (mode == null) {
      throw FormatException('rounding.mode no reconocido: "$rawMode"');
    }

    final strip = json['strip_trailing_zeros'] as bool? ?? false;
    return RoundingPolicy(
      decimals: decimals,
      mode: mode,
      stripTrailingZeros: strip,
    );
  }

  Map<String, dynamic> toJson() => {
        'decimals': decimals,
        'mode': mode.wireName,
        if (stripTrailingZeros) 'strip_trailing_zeros': true,
      };

  /// Redondea [value] según [decimals] y [mode].
  double round(double value) {
    if (!value.isFinite) {
      throw ArgumentError.value(value, 'value', 'Debe ser un número finito.');
    }

    final factor = math.pow(10, decimals).toDouble();
    final scaled = value * factor;

    final int roundedInt = switch (mode) {
      RoundingMode.halfUp => _roundHalfUp(scaled),
      RoundingMode.halfEven => _roundHalfEven(scaled),
      RoundingMode.floor => _roundFloor(scaled),
      RoundingMode.ceil => _roundCeil(scaled),
      RoundingMode.truncate => _roundTruncate(scaled),
    };

    final result = roundedInt / factor;
    return result == 0.0 ? 0.0 : result;
  }

  /// Redondea y formatea [value] devolviendo valor crudo, redondeado y texto.
  RoundingResult apply(double value) {
    final rounded = round(value);
    return RoundingResult(
      rawValue: value,
      roundedValue: rounded,
      formatted: formatRounded(rounded),
    );
  }

  /// Formatea un valor ya redondeado con la cantidad de decimales configurada.
  String formatRounded(double rounded) {
    final normalized = rounded == 0.0 ? 0.0 : rounded;
    var text = normalized.toStringAsFixed(decimals);
    if (stripTrailingZeros && decimals > 0 && text.contains('.')) {
      text = text.replaceFirst(RegExp(r'0+$'), '');
      if (text.endsWith('.')) {
        text = text.substring(0, text.length - 1);
      }
    }
    if (text == '-0' || text == '-0.0' || RegExp(r'^-0\.0+$').hasMatch(text)) {
      text = text.substring(1);
    }
    return text;
  }

  static int _roundHalfUp(double scaled) {
    final absVal = scaled.abs();
    final base = absVal.floor();
    final frac = absVal - base;
    final mag = (frac + _epsilon) >= 0.5 ? base + 1 : base;
    return scaled < 0 ? -mag : mag;
  }

  static int _roundHalfEven(double scaled) {
    final absVal = scaled.abs();
    final base = absVal.floor();
    final frac = absVal - base;
    final int mag;
    if ((frac - 0.5).abs() <= _epsilon) {
      mag = base.isEven ? base : base + 1;
    } else if (frac > 0.5) {
      mag = base + 1;
    } else {
      mag = base;
    }
    return scaled < 0 ? -mag : mag;
  }

  static int _roundFloor(double scaled) {
    final nearest = scaled.round();
    if ((scaled - nearest).abs() <= _epsilon) {
      return nearest;
    }
    return scaled.floor();
  }

  static int _roundCeil(double scaled) {
    final nearest = scaled.round();
    if ((scaled - nearest).abs() <= _epsilon) {
      return nearest;
    }
    return scaled.ceil();
  }

  static int _roundTruncate(double scaled) {
    final nearest = scaled.round();
    if ((scaled - nearest).abs() <= _epsilon) {
      return nearest;
    }
    return scaled.truncate();
  }

  @override
  bool operator ==(Object other) =>
      other is RoundingPolicy &&
      other.decimals == decimals &&
      other.mode == mode &&
      other.stripTrailingZeros == stripTrailingZeros;

  @override
  int get hashCode => Object.hash(decimals, mode, stripTrailingZeros);
}
