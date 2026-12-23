import 'package:flutter/material.dart';

import '../tokens/app_platform_tokens.dart';

/// Clases de viewport soportadas por el layout adaptable de MedNexo (#159).
enum AppViewportClass {
  compactPhone, // < 360 dp
  phone, // 360 - 719 dp
  tablet, // 720 - 1023 dp
  desktopWide, // >= 1024 dp
}

/// Contenedor adaptable con SafeArea, ancho máximo de lectura y acotado seguro
/// de text scaling (`0.85`–`2.0`) para teléfono pequeño, tablet/foldable,
/// landscape y PWA (#159).
class AppResponsiveLayout extends StatelessWidget {
  const AppResponsiveLayout({
    super.key,
    required this.child,
    this.applySafeArea = true,
    this.clampTextScale = true,
    this.minTextScale = 0.85,
    this.maxTextScale = 2.0,
    this.maxWidthOverride,
  });

  final Widget child;
  final bool applySafeArea;
  final bool clampTextScale;
  final double minTextScale;
  final double maxTextScale;
  final double? maxWidthOverride;

  static AppViewportClass classifyWidth(double width) {
    if (width < 360) return AppViewportClass.compactPhone;
    if (width < AppPlatformTokens.wideBreakpoint) return AppViewportClass.phone;
    if (width < 1024) return AppViewportClass.tablet;
    return AppViewportClass.desktopWide;
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final effectiveMedia = clampTextScale
        ? media.copyWith(
            textScaler: media.textScaler.clamp(
              minScaleFactor: minTextScale,
              maxScaleFactor: maxTextScale,
            ),
          )
        : media;

    final maxWidth = maxWidthOverride ??
        AppPlatformTokens.contentMaxWidth(effectiveMedia.size.width);
    final horizontalPadding =
        AppPlatformTokens.screenHorizontalPadding(effectiveMedia.size.width);

    Widget content = Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Padding(
          padding: horizontalPadding,
          child: child,
        ),
      ),
    );

    if (applySafeArea) {
      content = SafeArea(child: content);
    }

    if (clampTextScale) {
      content = MediaQuery(data: effectiveMedia, child: content);
    }

    return content;
  }
}
