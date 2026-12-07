import 'package:flutter/widgets.dart';

/// Escala cerrada de espaciado de MedNexo.
///
/// Todas las pantallas y componentes base deben usar estos tokens en lugar de
/// literales numéricos sueltos para mantener un ritmo visual consistente.
abstract final class AppSpacing {
  static const double micro = 2;
  static const double xxs = 4;
  static const double xs = 8;
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 20;
  static const double xl = 24;
  static const double xxl = 32;

  /// Grosor de la barra de acento lateral en tarjetas.
  static const double accentBarWidth = 3.5;

  /// Separación estándar entre secciones apiladas.
  static const double sectionGap = md;

  /// Ancho máximo recomendado para contenido legible en tablet/landscape.
  static const double contentMaxWidth = 560;

  /// Ancho máximo recomendado para formularios de acceso y recuperación.
  static const double authMaxWidth = 420;

  static const EdgeInsets screenPadding = EdgeInsets.all(md);
  static const EdgeInsets screenHorizontal =
      EdgeInsets.symmetric(horizontal: md);
  static const EdgeInsets cardPadding = EdgeInsets.all(md);
  static const EdgeInsets cardCompactPadding = EdgeInsets.all(sm);
}
