import 'package:flutter/widgets.dart';

/// Tokens cerrados de movimiento de MedNexo.
///
/// Todas las transiciones deben resolver su duración vía [durationOf] para
/// respetar automáticamente la preferencia de accesibilidad del sistema
/// (`MediaQuery.disableAnimationsOf`).
abstract final class AppMotion {
  /// Micro-interacciones: selección de muestras, favoritos, iconos de estado.
  static const Duration fast = Duration(milliseconds: 160);

  /// Cambios de estado y revelación de resultados (calculadoras, requisitos).
  static const Duration normal = Duration(milliseconds: 220);

  /// Transiciones de contenedor o panel.
  static const Duration slow = Duration(milliseconds: 320);

  /// Ciclo de pulso suave para estados skeleton de carga.
  static const Duration skeletonPulse = Duration(milliseconds: 1100);

  static const Curve standard = Curves.easeOut;
  static const Curve emphasized = Curves.easeOutCubic;
  static const Curve smooth = Curves.easeInOut;

  /// Devuelve [Duration.zero] si el usuario desactivó animaciones en el SO.
  static Duration durationOf(BuildContext context, Duration target) {
    return MediaQuery.disableAnimationsOf(context) ? Duration.zero : target;
  }
}
