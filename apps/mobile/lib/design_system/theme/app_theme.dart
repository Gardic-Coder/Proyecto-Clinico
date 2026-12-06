import 'package:flutter/material.dart';

import '../tokens/app_colors.dart';
import '../tokens/app_radius.dart';
import '../tokens/app_spacing.dart';
import '../tokens/app_typography.dart';

/// Constructor central de `ThemeData` para MedNexo.
///
/// Combina la familia neutra clínica (`AppNeutralColors`), la paleta de acento
/// seleccionada (`MedNexoPalette`) y los colores semánticos invariantes
/// (`MedNexoSemanticColors`) en modo claro u oscuro.
abstract final class AppTheme {
  static ThemeData build({
    required MedNexoPalette palette,
    required Brightness brightness,
  }) {
    final isDark = brightness == Brightness.dark;
    final semantic =
        isDark ? MedNexoSemanticColors.dark : MedNexoSemanticColors.light;

    final canvas =
        isDark ? AppNeutralColors.darkCanvas : AppNeutralColors.lightCanvas;
    final surface =
        isDark ? AppNeutralColors.darkSurface : AppNeutralColors.lightSurface;
    final surfaceSubtle = isDark
        ? AppNeutralColors.darkSurfaceSubtle
        : AppNeutralColors.lightSurfaceSubtle;
    final surfaceHigh = isDark
        ? AppNeutralColors.darkSurfaceHigh
        : AppNeutralColors.lightSurfaceHigh;
    final border =
        isDark ? AppNeutralColors.darkBorder : AppNeutralColors.lightBorder;
    final borderStrong = isDark
        ? AppNeutralColors.darkBorderStrong
        : AppNeutralColors.lightBorderStrong;
    final textPrimary = isDark
        ? AppNeutralColors.darkTextPrimary
        : AppNeutralColors.lightTextPrimary;
    final textSecondary = isDark
        ? AppNeutralColors.darkTextSecondary
        : AppNeutralColors.lightTextSecondary;

    final primary = isDark ? palette.darkPrimary : palette.lightPrimary;
    final onPrimary = isDark ? palette.darkOnPrimary : palette.lightOnPrimary;
    final primaryContainer =
        isDark ? palette.darkPrimaryContainer : palette.lightPrimaryContainer;
    final onPrimaryContainer = isDark
        ? palette.darkOnPrimaryContainer
        : palette.lightOnPrimaryContainer;
    final secondary = isDark ? palette.darkSecondary : palette.lightSecondary;
    final onSecondary =
        isDark ? palette.darkOnSecondary : palette.lightOnSecondary;
    final secondaryContainer = isDark
        ? palette.darkSecondaryContainer
        : palette.lightSecondaryContainer;
    final onSecondaryContainer = isDark
        ? palette.darkOnSecondaryContainer
        : palette.lightOnSecondaryContainer;

    final error =
        isDark ? AppNeutralColors.darkError : AppNeutralColors.lightError;
    final onError =
        isDark ? AppNeutralColors.darkOnError : AppNeutralColors.lightOnError;
    final errorContainer = isDark
        ? AppNeutralColors.darkErrorContainer
        : AppNeutralColors.lightErrorContainer;
    final onErrorContainer = isDark
        ? AppNeutralColors.darkOnErrorContainer
        : AppNeutralColors.lightOnErrorContainer;

    final colorScheme = ColorScheme(
      brightness: brightness,
      primary: primary,
      onPrimary: onPrimary,
      primaryContainer: primaryContainer,
      onPrimaryContainer: onPrimaryContainer,
      secondary: secondary,
      onSecondary: onSecondary,
      secondaryContainer: secondaryContainer,
      onSecondaryContainer: onSecondaryContainer,
      tertiary: semantic.info,
      onTertiary: semantic.onInfo,
      tertiaryContainer: semantic.infoContainer,
      onTertiaryContainer: semantic.onInfoContainer,
      error: error,
      onError: onError,
      errorContainer: errorContainer,
      onErrorContainer: onErrorContainer,
      surface: surface,
      onSurface: textPrimary,
      onSurfaceVariant: textSecondary,
      outline: borderStrong,
      outlineVariant: border,
      shadow: Colors.black,
      scrim: Colors.black54,
      inverseSurface: isDark
          ? AppNeutralColors.lightSurface
          : AppNeutralColors.darkSurface,
      onInverseSurface: isDark
          ? AppNeutralColors.lightTextPrimary
          : AppNeutralColors.darkTextPrimary,
      inversePrimary: isDark ? palette.lightPrimary : palette.darkPrimary,
      surfaceContainerLowest: isDark ? canvas : surface,
      surfaceContainerLow: canvas,
      surfaceContainer: surfaceSubtle,
      surfaceContainerHigh: surfaceHigh,
      surfaceContainerHighest: surfaceHigh,
    );

    final textTheme = AppTypography.textTheme(
      primaryText: textPrimary,
      secondaryText: textSecondary,
    );

    final inputBorder = OutlineInputBorder(
      borderRadius: const BorderRadius.all(Radius.circular(12)),
      borderSide: BorderSide(color: border),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: canvas,
      textTheme: textTheme,
      extensions: [semantic],
      appBarTheme: AppBarTheme(
        toolbarHeight: 56,
        backgroundColor: surface,
        foregroundColor: textPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: textTheme.titleLarge,
        shape: Border(
          bottom: BorderSide(color: border.withValues(alpha: 0.85)),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        height: 68,
        indicatorColor: primaryContainer,
        indicatorShape: const StadiumBorder(),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            size: 22,
            color: selected ? onPrimaryContainer : textSecondary,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return textTheme.labelSmall?.copyWith(
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? primary : textSecondary,
          );
        }),
      ),
      cardTheme: CardThemeData(
        color: surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.mdAll,
          side: BorderSide(color: border),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isDark ? surfaceSubtle : surface,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: 14,
        ),
        border: inputBorder,
        enabledBorder: inputBorder,
        focusedBorder: OutlineInputBorder(
          borderRadius: const BorderRadius.all(Radius.circular(12)),
          borderSide: BorderSide(color: primary, width: 1.8),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: const BorderRadius.all(Radius.circular(12)),
          borderSide: BorderSide(color: error),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: const BorderRadius.all(Radius.circular(12)),
          borderSide: BorderSide(color: error, width: 1.8),
        ),
        labelStyle: textTheme.bodyMedium?.copyWith(color: textSecondary),
        hintStyle: textTheme.bodyMedium?.copyWith(
          color: textSecondary.withValues(alpha: 0.8),
        ),
        prefixIconColor: textSecondary,
        suffixIconColor: textSecondary,
      ),
      chipTheme: ChipThemeData(
        backgroundColor: surface,
        selectedColor: primaryContainer,
        disabledColor: surfaceSubtle,
        showCheckmark: false,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.xs,
          vertical: 2,
        ),
        labelPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxs),
        shape: const RoundedRectangleBorder(borderRadius: AppRadius.pillAll),
        side: WidgetStateBorderSide.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return BorderSide(color: primary.withValues(alpha: 0.32));
          }
          return BorderSide(color: border);
        }),
        labelStyle: textTheme.labelMedium?.copyWith(
          color: textPrimary,
          fontWeight: FontWeight.w500,
        ),
        secondaryLabelStyle: textTheme.labelMedium?.copyWith(
          color: onPrimaryContainer,
          fontWeight: FontWeight.w600,
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: primary,
        foregroundColor: onPrimary,
        elevation: 2,
        highlightElevation: 4,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(16)),
        ),
        extendedTextStyle: textTheme.labelLarge?.copyWith(color: onPrimary),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.sm,
          ),
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(12)),
          ),
          textStyle: textTheme.labelLarge,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.sm,
          ),
          side: BorderSide(color: borderStrong),
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(12)),
          ),
          textStyle: textTheme.labelLarge,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: AppSpacing.xs,
          ),
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(12)),
          ),
          textStyle: textTheme.labelLarge,
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          visualDensity: VisualDensity.compact,
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: AppRadius.smAll),
          ),
          side: WidgetStatePropertyAll(BorderSide(color: border)),
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return primaryContainer;
            }
            return surfaceSubtle;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return onPrimaryContainer;
            }
            return textSecondary;
          }),
          textStyle: WidgetStatePropertyAll(textTheme.labelMedium),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: border,
        thickness: 1,
        space: 1,
      ),
      listTileTheme: ListTileThemeData(
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.xxs,
        ),
        iconColor: textSecondary,
        titleTextStyle: textTheme.bodyMedium?.copyWith(
          fontWeight: FontWeight.w500,
          color: textPrimary,
        ),
        subtitleTextStyle: textTheme.bodySmall,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.lgAll,
          side: BorderSide(color: border),
        ),
        titleTextStyle: textTheme.titleLarge,
        contentTextStyle: textTheme.bodyMedium,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadius.lg),
          ),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: surface,
        surfaceTintColor: Colors.transparent,
        elevation: 4,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.mdAll,
          side: BorderSide(color: border),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        elevation: 2,
        backgroundColor: isDark
            ? AppNeutralColors.lightSurface
            : AppNeutralColors.darkSurface,
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          color: isDark
              ? AppNeutralColors.lightTextPrimary
              : AppNeutralColors.darkTextPrimary,
        ),
        shape: const RoundedRectangleBorder(borderRadius: AppRadius.mdAll),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: primary,
        linearTrackColor: surfaceSubtle,
      ),
    );
  }
}
