import 'package:flutter/widgets.dart';

/// Escala cerrada de radios de borde para MedNexo.
///
/// Evita mezclar esquinas arbitrarias entre botones, tarjetas y modales.
abstract final class AppRadius {
  /// Inputs, botones, banners compactos y chips pequeños.
  static const double sm = 10;

  /// Tarjetas, secciones y contenedores de contenido.
  static const double md = 14;

  /// Diálogos y hojas modales.
  static const double lg = 20;

  /// Píldoras, indicadores de navegación y badges circulares.
  static const double pill = 999;

  static const BorderRadius smAll = BorderRadius.all(Radius.circular(sm));
  static const BorderRadius mdAll = BorderRadius.all(Radius.circular(md));
  static const BorderRadius lgAll = BorderRadius.all(Radius.circular(lg));
  static const BorderRadius pillAll = BorderRadius.all(Radius.circular(pill));
}
