import 'package:flutter/widgets.dart';

/// Escala cerrada de radios de borde para MedNexo.
///
/// Evita mezclar esquinas arbitrarias entre botones, tarjetas y modales.
abstract final class AppRadius {
  /// Etiquetas compactas, chips de metadatos y mini-insignias.
  static const double xs = 6;

  /// Inputs, botones, banners compactos y chips pequeños.
  static const double sm = 10;

  /// Campos de texto, botones principales y badges medianos.
  static const double input = 12;

  /// Tarjetas, secciones y contenedores de contenido.
  static const double md = 14;

  /// Botones flotantes (FAB) y paneles destacados.
  static const double fab = 16;

  /// Emblemas con halo y contenedores de estado.
  static const double badgeHalo = 18;

  /// Diálogos y hojas modales.
  static const double lg = 20;

  /// Píldoras, indicadores de navegación y badges circulares.
  static const double pill = 999;

  static const BorderRadius xsAll = BorderRadius.all(Radius.circular(xs));
  static const BorderRadius smAll = BorderRadius.all(Radius.circular(sm));
  static const BorderRadius inputAll = BorderRadius.all(Radius.circular(input));
  static const BorderRadius mdAll = BorderRadius.all(Radius.circular(md));
  static const BorderRadius fabAll = BorderRadius.all(Radius.circular(fab));
  static const BorderRadius badgeHaloAll =
      BorderRadius.all(Radius.circular(badgeHalo));
  static const BorderRadius lgAll = BorderRadius.all(Radius.circular(lg));
  static const BorderRadius pillAll = BorderRadius.all(Radius.circular(pill));
}
