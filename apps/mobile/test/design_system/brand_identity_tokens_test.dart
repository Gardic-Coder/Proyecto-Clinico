import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/design_system/design_system.dart';
import 'package:xml/xml.dart';

double _contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final lighter = math.max(la, lb);
  final darker = math.min(la, lb);
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  group('Identidad visual y guía de marca v1 (#153)', () {
    test('todas las paletas y colores semánticos cumplen contraste WCAG AA (>= 4.5:1)',
        () {
      for (final palette in MedNexoPalette.values) {
        expect(
          _contrastRatio(palette.lightPrimary, palette.lightOnPrimary),
          greaterThanOrEqualTo(4.5),
          reason: '${palette.internalName} light primary/onPrimary',
        );
        expect(
          _contrastRatio(
            palette.lightPrimaryContainer,
            palette.lightOnPrimaryContainer,
          ),
          greaterThanOrEqualTo(4.5),
          reason: '${palette.internalName} light container',
        );
        expect(
          _contrastRatio(palette.darkPrimary, palette.darkOnPrimary),
          greaterThanOrEqualTo(4.5),
          reason: '${palette.internalName} dark primary/onPrimary',
        );
        expect(
          _contrastRatio(
            palette.darkPrimaryContainer,
            palette.darkOnPrimaryContainer,
          ),
          greaterThanOrEqualTo(4.5),
          reason: '${palette.internalName} dark container',
        );
      }

      // Neutros principales sobre canvas/surface
      expect(
        _contrastRatio(
          AppNeutralColors.lightTextPrimary,
          AppNeutralColors.lightSurface,
        ),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(
          AppNeutralColors.lightTextSecondary,
          AppNeutralColors.lightSurface,
        ),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(
          AppNeutralColors.darkTextPrimary,
          AppNeutralColors.darkSurface,
        ),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(
          AppNeutralColors.darkTextSecondary,
          AppNeutralColors.darkSurface,
        ),
        greaterThanOrEqualTo(4.5),
      );

      // Semánticos en claro y oscuro
      for (final semantic in const [
        MedNexoSemanticColors.light,
        MedNexoSemanticColors.dark,
      ]) {
        expect(
          _contrastRatio(semantic.successContainer, semantic.onSuccessContainer),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrastRatio(semantic.warningContainer, semantic.onWarningContainer),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrastRatio(semantic.infoContainer, semantic.onInfoContainer),
          greaterThanOrEqualTo(4.5),
        );
      }
    });

    test('AppTypography.tabular activa tabular figures sin dependencias de red',
        () {
      final theme = AppTypography.textTheme(
        primaryText: AppNeutralColors.lightTextPrimary,
        secondaryText: AppNeutralColors.lightTextSecondary,
      );
      final tabular = AppTypography.tabular(theme.headlineSmall!);
      expect(tabular.fontFeatures, contains(const FontFeature.tabularFigures()));
      expect(theme.bodyMedium?.fontFamily, isNull);
    });

    test('docs/design/brand-identity.md y los 5 SVG maestros existen, son XML válido y sin URLs de red',
        () async {
      final guide = File('../../docs/design/brand-identity.md');
      expect(await guide.exists(), isTrue);
      final guideText = await guide.readAsString();
      expect(guideText, contains('clinicalTeal'));
      expect(guideText, contains('PWA'));
      expect(guideText, contains('iOS'));
      expect(guideText, contains('AppTypography.tabular'));

      const svgs = [
        '../../docs/design/assets/mednexo-mark-positive.svg',
        '../../docs/design/assets/mednexo-mark-negative.svg',
        '../../docs/design/assets/mednexo-mark-monochrome.svg',
        '../../docs/design/assets/mednexo-wordmark-positive.svg',
        '../../docs/design/assets/mednexo-wordmark-negative.svg',
      ];
      for (final path in svgs) {
        final file = File(path);
        expect(await file.exists(), isTrue, reason: 'Falta $path');
        final content = await file.readAsString();
        final doc = XmlDocument.parse(content);
        expect(doc.rootElement.name.local, 'svg');
        // No recursos externos (solo xmlns oficial de W3C)
        final withoutXmlns = content.replaceAll(
          'http://www.w3.org/2000/svg',
          '',
        );
        expect(withoutXmlns, isNot(contains('http://')));
        expect(withoutXmlns, isNot(contains('https://')));
      }
    });
  });
}
