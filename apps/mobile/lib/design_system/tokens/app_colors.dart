import 'package:flutter/material.dart';

/// Paletas de color personalizables disponibles en MedNexo.
///
/// Los nombres internos (`internalName`) son solo para identificación en código
/// y accesibilidad; la interfaz presenta únicamente la muestra de color.
enum MedNexoPalette {
  clinicalTeal(
    storageKey: 'clinical_teal',
    internalName: 'Teal clínico',
    lightPrimary: Color(0xFF0E7C86),
    lightOnPrimary: Color(0xFFFFFFFF),
    lightPrimaryContainer: Color(0xFFD6F0F2),
    lightOnPrimaryContainer: Color(0xFF06373C),
    lightSecondary: Color(0xFF3E6368),
    lightOnSecondary: Color(0xFFFFFFFF),
    lightSecondaryContainer: Color(0xFFE3EFF0),
    lightOnSecondaryContainer: Color(0xFF173135),
    darkPrimary: Color(0xFF4FD1DB),
    darkOnPrimary: Color(0xFF042D31),
    darkPrimaryContainer: Color(0xFF11444A),
    darkOnPrimaryContainer: Color(0xFFC9F3F6),
    darkSecondary: Color(0xFF9AC2C6),
    darkOnSecondary: Color(0xFF122E31),
    darkSecondaryContainer: Color(0xFF1F383C),
    darkOnSecondaryContainer: Color(0xFFD4ECEF),
  ),
  hospitalBlue(
    storageKey: 'hospital_blue',
    internalName: 'Azul hospitalario',
    lightPrimary: Color(0xFF1D56B8),
    lightOnPrimary: Color(0xFFFFFFFF),
    lightPrimaryContainer: Color(0xFFDBE8FF),
    lightOnPrimaryContainer: Color(0xFF0B2759),
    lightSecondary: Color(0xFF475E82),
    lightOnSecondary: Color(0xFFFFFFFF),
    lightSecondaryContainer: Color(0xFFE6EEF9),
    lightOnSecondaryContainer: Color(0xFF1C2D47),
    darkPrimary: Color(0xFF79AEFF),
    darkOnPrimary: Color(0xFF07234F),
    darkPrimaryContainer: Color(0xFF17386E),
    darkOnPrimaryContainer: Color(0xFFD9E8FF),
    darkSecondary: Color(0xFFA3B8D8),
    darkOnSecondary: Color(0xFF162842),
    darkSecondaryContainer: Color(0xFF22334C),
    darkOnSecondaryContainer: Color(0xFFD9E6F9),
  ),
  surgicalEmerald(
    storageKey: 'surgical_emerald',
    internalName: 'Verde quirófano',
    lightPrimary: Color(0xFF147A5B),
    lightOnPrimary: Color(0xFFFFFFFF),
    lightPrimaryContainer: Color(0xFFD3F2E7),
    lightOnPrimaryContainer: Color(0xFF073828),
    lightSecondary: Color(0xFF42665A),
    lightOnSecondary: Color(0xFFFFFFFF),
    lightSecondaryContainer: Color(0xFFE3F0EB),
    lightOnSecondaryContainer: Color(0xFF19332A),
    darkPrimary: Color(0xFF4FD5A9),
    darkOnPrimary: Color(0xFF053022),
    darkPrimaryContainer: Color(0xFF114635),
    darkOnPrimaryContainer: Color(0xFFCBF3E5),
    darkSecondary: Color(0xFF9BC4B6),
    darkOnSecondary: Color(0xFF132F26),
    darkSecondaryContainer: Color(0xFF203A31),
    darkOnSecondaryContainer: Color(0xFFD4ECE4),
  ),
  neutralGraphite(
    storageKey: 'neutral_graphite',
    internalName: 'Grafito neutro',
    lightPrimary: Color(0xFF334155),
    lightOnPrimary: Color(0xFFFFFFFF),
    lightPrimaryContainer: Color(0xFFE2E8F0),
    lightOnPrimaryContainer: Color(0xFF0F172A),
    lightSecondary: Color(0xFF4E5D73),
    lightOnSecondary: Color(0xFFFFFFFF),
    lightSecondaryContainer: Color(0xFFEAEEF4),
    lightOnSecondaryContainer: Color(0xFF1E293B),
    darkPrimary: Color(0xFFCBD5E1),
    darkOnPrimary: Color(0xFF0F172A),
    darkPrimaryContainer: Color(0xFF2B3646),
    darkOnPrimaryContainer: Color(0xFFE8EEF5),
    darkSecondary: Color(0xFF94A3B8),
    darkOnSecondary: Color(0xFF141D2B),
    darkSecondaryContainer: Color(0xFF232D3B),
    darkOnSecondaryContainer: Color(0xFFD7E0EA),
  ),
  cardioBurgundy(
    storageKey: 'cardio_burgundy',
    internalName: 'Burdeos clínico',
    lightPrimary: Color(0xFF9F1D45),
    lightOnPrimary: Color(0xFFFFFFFF),
    lightPrimaryContainer: Color(0xFFFCE1EA),
    lightOnPrimaryContainer: Color(0xFF4D091F),
    lightSecondary: Color(0xFF724B58),
    lightOnSecondary: Color(0xFFFFFFFF),
    lightSecondaryContainer: Color(0xFFF4E7EB),
    lightOnSecondaryContainer: Color(0xFF3A1D27),
    darkPrimary: Color(0xFFF47FA1),
    darkOnPrimary: Color(0xFF46081B),
    darkPrimaryContainer: Color(0xFF5D1930),
    darkOnPrimaryContainer: Color(0xFFFCE0E9),
    darkSecondary: Color(0xFFD1A4B2),
    darkOnSecondary: Color(0xFF381A24),
    darkSecondaryContainer: Color(0xFF422630),
    darkOnSecondaryContainer: Color(0xFFF2DAE2),
  );

  const MedNexoPalette({
    required this.storageKey,
    required this.internalName,
    required this.lightPrimary,
    required this.lightOnPrimary,
    required this.lightPrimaryContainer,
    required this.lightOnPrimaryContainer,
    required this.lightSecondary,
    required this.lightOnSecondary,
    required this.lightSecondaryContainer,
    required this.lightOnSecondaryContainer,
    required this.darkPrimary,
    required this.darkOnPrimary,
    required this.darkPrimaryContainer,
    required this.darkOnPrimaryContainer,
    required this.darkSecondary,
    required this.darkOnSecondary,
    required this.darkSecondaryContainer,
    required this.darkOnSecondaryContainer,
  });

  final String storageKey;
  final String internalName;

  final Color lightPrimary;
  final Color lightOnPrimary;
  final Color lightPrimaryContainer;
  final Color lightOnPrimaryContainer;
  final Color lightSecondary;
  final Color lightOnSecondary;
  final Color lightSecondaryContainer;
  final Color lightOnSecondaryContainer;

  final Color darkPrimary;
  final Color darkOnPrimary;
  final Color darkPrimaryContainer;
  final Color darkOnPrimaryContainer;
  final Color darkSecondary;
  final Color darkOnSecondary;
  final Color darkSecondaryContainer;
  final Color darkOnSecondaryContainer;

  /// Color principal mostrado en el selector circular para el brillo activo.
  Color swatchColor(Brightness brightness) {
    return brightness == Brightness.dark ? darkPrimary : lightPrimary;
  }

  /// Color de contraste para el icono de verificación sobre la muestra.
  Color onSwatchColor(Brightness brightness) {
    return brightness == Brightness.dark ? darkOnPrimary : lightOnPrimary;
  }

  static MedNexoPalette fromStorageKey(String? raw) {
    if (raw == null || raw.isEmpty) return MedNexoPalette.clinicalTeal;
    for (final palette in MedNexoPalette.values) {
      if (palette.storageKey == raw) return palette;
    }
    return MedNexoPalette.clinicalTeal;
  }
}

/// Familia única de neutros clínicos (pizarra fría) para modo claro y oscuro.
abstract final class AppNeutralColors {
  // Modo claro (consulta diurna)
  static const Color lightCanvas = Color(0xFFF3F6FA);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightSurfaceSubtle = Color(0xFFEDF2F7);
  static const Color lightSurfaceHigh = Color(0xFFE3EAF2);
  static const Color lightBorder = Color(0xFFDCE4EC);
  static const Color lightBorderStrong = Color(0xFFC0CCD8);
  static const Color lightTextPrimary = Color(0xFF0F172A);
  static const Color lightTextSecondary = Color(0xFF475569);
  static const Color lightError = Color(0xFFC62828);
  static const Color lightOnError = Color(0xFFFFFFFF);
  static const Color lightErrorContainer = Color(0xFFFDECEC);
  static const Color lightOnErrorContainer = Color(0xFF7F1D1D);

  // Modo oscuro (guardias nocturnas)
  static const Color darkCanvas = Color(0xFF0B1017);
  static const Color darkSurface = Color(0xFF141B24);
  static const Color darkSurfaceSubtle = Color(0xFF1B2430);
  static const Color darkSurfaceHigh = Color(0xFF243040);
  static const Color darkBorder = Color(0xFF263242);
  static const Color darkBorderStrong = Color(0xFF38485C);
  static const Color darkTextPrimary = Color(0xFFE6EDF3);
  static const Color darkTextSecondary = Color(0xFF9AA8BA);
  static const Color darkError = Color(0xFFF87171);
  static const Color darkOnError = Color(0xFF3B0909);
  static const Color darkErrorContainer = Color(0xFF3A161A);
  static const Color darkOnErrorContainer = Color(0xFFFECACA);

  // Sombras ambientales (solo modo claro) y superficies de visor multimedia
  static const Color lightShadowCard = Color(0x0D0F172A);
  static const Color lightShadowNav = Color(0x0A0F172A);
  static const Color mediaBackdrop = Color(0xDD000000);
  static const Color mediaOverlay = Color(0x8A000000);
  static const Color mediaOnOverlay = Color(0xB3FFFFFF);
}

/// Paleta categórica accesible (contraste WCAG AA en claro y oscuro) para
/// distinguir campos clínicos en la libreta inteligente y vistas de fragmentos.
abstract final class AppFieldPalette {
  static const List<Color> light = <Color>[
    Color(0xFF00695C),
    Color(0xFF4527A0),
    Color(0xFFAD1457),
    Color(0xFFB84B00),
    Color(0xFF2E7D32),
    Color(0xFF37474F),
    Color(0xFF6A1B9A),
    Color(0xFF006978),
  ];

  static const List<Color> dark = <Color>[
    Color(0xFF4DB6AC),
    Color(0xFFB39DDB),
    Color(0xFFF48FB1),
    Color(0xFFFFB74D),
    Color(0xFF81C784),
    Color(0xFFB0BEC5),
    Color(0xFFCE93D8),
    Color(0xFF4DD0E1),
  ];

  static Color colorAt(int index, {required Brightness brightness}) {
    final palette = brightness == Brightness.dark ? dark : light;
    return palette[index % palette.length];
  }
}

/// Colores semánticos clínicos invariantes ante cambios de paleta.
@immutable
class MedNexoSemanticColors extends ThemeExtension<MedNexoSemanticColors> {
  const MedNexoSemanticColors({
    required this.success,
    required this.onSuccess,
    required this.successContainer,
    required this.onSuccessContainer,
    required this.warning,
    required this.onWarning,
    required this.warningContainer,
    required this.onWarningContainer,
    required this.info,
    required this.onInfo,
    required this.infoContainer,
    required this.onInfoContainer,
    required this.borderSubtle,
    required this.surfaceSubtle,
    required this.skeletonBase,
    required this.skeletonHighlight,
  });

  final Color success;
  final Color onSuccess;
  final Color successContainer;
  final Color onSuccessContainer;

  final Color warning;
  final Color onWarning;
  final Color warningContainer;
  final Color onWarningContainer;

  final Color info;
  final Color onInfo;
  final Color infoContainer;
  final Color onInfoContainer;

  final Color borderSubtle;
  final Color surfaceSubtle;
  final Color skeletonBase;
  final Color skeletonHighlight;

  static const MedNexoSemanticColors light = MedNexoSemanticColors(
    success: Color(0xFF157347),
    onSuccess: Color(0xFFFFFFFF),
    successContainer: Color(0xFFE6F5ED),
    onSuccessContainer: Color(0xFF0D462B),
    warning: Color(0xFFB45309),
    onWarning: Color(0xFFFFFFFF),
    warningContainer: Color(0xFFFEF3E2),
    onWarningContainer: Color(0xFF6B3105),
    info: Color(0xFF1D4ED8),
    onInfo: Color(0xFFFFFFFF),
    infoContainer: Color(0xFFE7F0FF),
    onInfoContainer: Color(0xFF102E7A),
    borderSubtle: AppNeutralColors.lightBorder,
    surfaceSubtle: AppNeutralColors.lightSurfaceSubtle,
    skeletonBase: Color(0xFFE2E8F0),
    skeletonHighlight: Color(0xFFF1F5F9),
  );

  static const MedNexoSemanticColors dark = MedNexoSemanticColors(
    success: Color(0xFF4ADE80),
    onSuccess: Color(0xFF052E16),
    successContainer: Color(0xFF123222),
    onSuccessContainer: Color(0xFFBBF7D0),
    warning: Color(0xFFFBBF24),
    onWarning: Color(0xFF3A1F03),
    warningContainer: Color(0xFF382710),
    onWarningContainer: Color(0xFFFDE68A),
    info: Color(0xFF60A5FA),
    onInfo: Color(0xFF0B2249),
    infoContainer: Color(0xFF142847),
    onInfoContainer: Color(0xFFBFDBFE),
    borderSubtle: AppNeutralColors.darkBorder,
    surfaceSubtle: AppNeutralColors.darkSurfaceSubtle,
    skeletonBase: Color(0xFF232C38),
    skeletonHighlight: Color(0xFF2F3B4A),
  );

  /// Obtiene la extensión semántica activa, con respaldo automático si el
  /// árbol de widgets usa un `ThemeData` por defecto en pruebas aisladas.
  static MedNexoSemanticColors of(BuildContext context) {
    final theme = Theme.of(context);
    final ext = theme.extension<MedNexoSemanticColors>();
    if (ext != null) return ext;
    return theme.brightness == Brightness.dark ? dark : light;
  }

  @override
  MedNexoSemanticColors copyWith({
    Color? success,
    Color? onSuccess,
    Color? successContainer,
    Color? onSuccessContainer,
    Color? warning,
    Color? onWarning,
    Color? warningContainer,
    Color? onWarningContainer,
    Color? info,
    Color? onInfo,
    Color? infoContainer,
    Color? onInfoContainer,
    Color? borderSubtle,
    Color? surfaceSubtle,
    Color? skeletonBase,
    Color? skeletonHighlight,
  }) {
    return MedNexoSemanticColors(
      success: success ?? this.success,
      onSuccess: onSuccess ?? this.onSuccess,
      successContainer: successContainer ?? this.successContainer,
      onSuccessContainer: onSuccessContainer ?? this.onSuccessContainer,
      warning: warning ?? this.warning,
      onWarning: onWarning ?? this.onWarning,
      warningContainer: warningContainer ?? this.warningContainer,
      onWarningContainer: onWarningContainer ?? this.onWarningContainer,
      info: info ?? this.info,
      onInfo: onInfo ?? this.onInfo,
      infoContainer: infoContainer ?? this.infoContainer,
      onInfoContainer: onInfoContainer ?? this.onInfoContainer,
      borderSubtle: borderSubtle ?? this.borderSubtle,
      surfaceSubtle: surfaceSubtle ?? this.surfaceSubtle,
      skeletonBase: skeletonBase ?? this.skeletonBase,
      skeletonHighlight: skeletonHighlight ?? this.skeletonHighlight,
    );
  }

  @override
  MedNexoSemanticColors lerp(
    covariant ThemeExtension<MedNexoSemanticColors>? other,
    double t,
  ) {
    if (other is! MedNexoSemanticColors) return this;
    return MedNexoSemanticColors(
      success: Color.lerp(success, other.success, t)!,
      onSuccess: Color.lerp(onSuccess, other.onSuccess, t)!,
      successContainer:
          Color.lerp(successContainer, other.successContainer, t)!,
      onSuccessContainer:
          Color.lerp(onSuccessContainer, other.onSuccessContainer, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      onWarning: Color.lerp(onWarning, other.onWarning, t)!,
      warningContainer:
          Color.lerp(warningContainer, other.warningContainer, t)!,
      onWarningContainer:
          Color.lerp(onWarningContainer, other.onWarningContainer, t)!,
      info: Color.lerp(info, other.info, t)!,
      onInfo: Color.lerp(onInfo, other.onInfo, t)!,
      infoContainer: Color.lerp(infoContainer, other.infoContainer, t)!,
      onInfoContainer: Color.lerp(onInfoContainer, other.onInfoContainer, t)!,
      borderSubtle: Color.lerp(borderSubtle, other.borderSubtle, t)!,
      surfaceSubtle: Color.lerp(surfaceSubtle, other.surfaceSubtle, t)!,
      skeletonBase: Color.lerp(skeletonBase, other.skeletonBase, t)!,
      skeletonHighlight:
          Color.lerp(skeletonHighlight, other.skeletonHighlight, t)!,
    );
  }
}
