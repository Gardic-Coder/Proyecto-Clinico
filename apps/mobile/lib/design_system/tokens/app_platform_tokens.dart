import 'package:flutter/material.dart';

import 'app_spacing.dart';

/// Tokens adaptativos por plataforma y ancho de viewport (Android, iOS, PWA).
///
/// Resuelve diferencias de ergonomía detrás de [TargetPlatform] y ancho de
/// pantalla, evitando ramificar componentes con `kIsWeb`.
abstract final class AppPlatformTokens {
  static const double wideBreakpoint = 720;
  static const double wideContentMaxWidth = 680;

  static bool isApple(TargetPlatform platform) {
    return platform == TargetPlatform.iOS || platform == TargetPlatform.macOS;
  }

  /// Física de desplazamiento nativa por plataforma (rebote en iOS/macOS,
  /// clamping en Android/desktop).
  static ScrollPhysics scrollPhysics(TargetPlatform platform) {
    if (isApple(platform)) {
      return const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      );
    }
    return const ClampingScrollPhysics();
  }

  /// Tamaño mínimo táctil recomendado (HIG 44pt en Apple, Material 48dp resto).
  static double minTouchTarget(TargetPlatform platform) {
    return isApple(platform) ? 44 : 48;
  }

  /// Ancho máximo de lectura adaptado al viewport actual.
  static double contentMaxWidth(double viewportWidth) {
    return viewportWidth >= wideBreakpoint
        ? wideContentMaxWidth
        : AppSpacing.contentMaxWidth;
  }

  /// Margen horizontal de pantalla adaptado a móvil vs tablet/PWA ancho.
  static EdgeInsets screenHorizontalPadding(double viewportWidth) {
    return EdgeInsets.symmetric(
      horizontal: viewportWidth >= wideBreakpoint ? AppSpacing.xl : AppSpacing.md,
    );
  }
}
