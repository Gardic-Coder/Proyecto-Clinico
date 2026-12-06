import 'package:flutter/material.dart';

import '../tokens/app_radius.dart';

/// Contenedor tonal reutilizable para iconos clínicos y encabezados de tarjeta.
class AppIconBadge extends StatelessWidget {
  const AppIconBadge({
    super.key,
    required this.icon,
    this.size = 40,
    this.iconSize = 20,
    this.backgroundColor,
    this.foregroundColor,
    this.borderColor,
    this.borderRadius,
    this.isCircle = false,
    this.useGradient = false,
  });

  final IconData icon;
  final double size;
  final double iconSize;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final Color? borderColor;
  final BorderRadiusGeometry? borderRadius;
  final bool isCircle;
  final bool useGradient;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = backgroundColor ?? scheme.primaryContainer;
    final fg = foregroundColor ?? scheme.onPrimaryContainer;
    final border = borderColor ?? scheme.primary.withValues(alpha: 0.14);
    final radius = isCircle ? null : (borderRadius ?? AppRadius.smAll);

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: useGradient ? null : bg,
        gradient: useGradient
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  bg,
                  bg.withValues(alpha: 0.72),
                ],
              )
            : null,
        shape: isCircle ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: radius,
        border: Border.all(color: border),
      ),
      child: Icon(icon, size: iconSize, color: fg),
    );
  }
}
