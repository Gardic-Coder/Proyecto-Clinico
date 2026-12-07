import 'package:flutter/material.dart';

import 'app_colors.dart';

/// Escala cerrada de elevación y sombras ambientales de MedNexo.
///
/// En modo claro usa sombras ambientales muy suaves para separar superficies
/// sin ruido visual; en modo oscuro (guardias nocturnas) prioriza contraste por
/// bordes y capas tonales en lugar de sombras proyectadas.
abstract final class AppElevation {
  static const double level0 = 0;
  static const double level1 = 1;
  static const double level2 = 2;
  static const double level3 = 4;

  static const List<BoxShadow> none = <BoxShadow>[];

  /// Sombra ambiental para tarjetas y contenedores principales.
  static List<BoxShadow> card(Brightness brightness) {
    if (brightness == Brightness.dark) return none;
    return const [
      BoxShadow(
        color: AppNeutralColors.lightShadowCard,
        blurRadius: 12,
        offset: Offset(0, 3),
      ),
    ];
  }

  /// Sombra ascendente sutil para barras de navegación inferiores.
  static List<BoxShadow> navBar(Brightness brightness) {
    if (brightness == Brightness.dark) return none;
    return const [
      BoxShadow(
        color: AppNeutralColors.lightShadowNav,
        blurRadius: 14,
        offset: Offset(0, -2),
      ),
    ];
  }

  /// Sombra tonal para emblemas destacados y elementos flotantes.
  static List<BoxShadow> accentGlow(Color color, Brightness brightness) {
    if (brightness == Brightness.dark) return none;
    return [
      BoxShadow(
        color: color.withValues(alpha: 0.25),
        blurRadius: 10,
        offset: const Offset(0, 3),
      ),
    ];
  }
}
