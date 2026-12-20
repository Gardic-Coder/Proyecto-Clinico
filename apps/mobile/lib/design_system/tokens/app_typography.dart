import 'package:flutter/material.dart';

/// Jerarquía tipográfica clínica de MedNexo.
///
/// Usa la tipografía nativa del sistema (100 % offline-first, sin descargas de
/// fuentes en red) con pesos, interlineados y contraste calibrados para lectura
/// rápida en consulta y guardias.
abstract final class AppTypography {
  static TextTheme textTheme({
    required Color primaryText,
    required Color secondaryText,
  }) {
    return TextTheme(
      headlineMedium: TextStyle(
        fontSize: 28,
        height: 1.2,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
        color: primaryText,
      ),
      headlineSmall: TextStyle(
        fontSize: 23,
        height: 1.24,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.35,
        color: primaryText,
      ),
      titleLarge: TextStyle(
        fontSize: 20,
        height: 1.26,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.25,
        color: primaryText,
      ),
      titleMedium: TextStyle(
        fontSize: 16,
        height: 1.32,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.15,
        color: primaryText,
      ),
      titleSmall: TextStyle(
        fontSize: 14,
        height: 1.35,
        fontWeight: FontWeight.w600,
        color: primaryText,
      ),
      bodyLarge: TextStyle(
        fontSize: 16,
        height: 1.45,
        fontWeight: FontWeight.w400,
        color: primaryText,
      ),
      bodyMedium: TextStyle(
        fontSize: 14.5,
        height: 1.48,
        fontWeight: FontWeight.w400,
        color: primaryText,
      ),
      bodySmall: TextStyle(
        fontSize: 12.5,
        height: 1.4,
        fontWeight: FontWeight.w400,
        color: secondaryText,
      ),
      labelLarge: TextStyle(
        fontSize: 14,
        height: 1.2,
        fontWeight: FontWeight.w600,
        color: primaryText,
      ),
      labelMedium: TextStyle(
        fontSize: 12.5,
        height: 1.2,
        fontWeight: FontWeight.w500,
        color: secondaryText,
      ),
      labelSmall: TextStyle(
        fontSize: 11.5,
        height: 1.2,
        fontWeight: FontWeight.w500,
        color: secondaryText,
      ),
    );
  }

  /// Activa cifras tabulares para valores numéricos, dosis y calculadoras.
  static TextStyle tabular(TextStyle base) {
    return base.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );
  }
}
