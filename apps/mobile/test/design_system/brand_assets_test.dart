import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/design_system/design_system.dart';

/// Lee cabecera IHDR de un PNG y devuelve (width, height).
(int, int) _readPngDimensions(File file) {
  final bytes = file.readAsBytesSync();
  expect(bytes.length, greaterThanOrEqualTo(24));
  // Firma PNG estándar: 89 50 4E 47 0D 0A 1A 0A
  expect(
    bytes.sublist(0, 8),
    equals([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
    reason: '${file.path} debe ser un PNG válido',
  );
  final data = ByteData.sublistView(bytes);
  return (data.getUint32(16, Endian.big), data.getUint32(20, Endian.big));
}

void main() {
  final mobileRoot = Directory.current;

  group('Assets de marca offline (#155)', () {
    test('Android adaptive icons incluyen monochrome y splash claro/oscuro', () {
      final monochrome = File(
        '${mobileRoot.path}/android/app/src/main/res/drawable/ic_launcher_monochrome.xml',
      );
      expect(monochrome.existsSync(), isTrue);
      expect(monochrome.readAsStringSync(), contains('<vector'));

      for (final name in [
        'ic_launcher.xml',
        'ic_launcher_a.xml',
        'ic_launcher_b.xml',
        'ic_launcher_c.xml',
      ]) {
        final f = File(
          '${mobileRoot.path}/android/app/src/main/res/mipmap-anydpi-v26/$name',
        );
        expect(f.existsSync(), isTrue, reason: 'Falta $name');
        final xml = f.readAsStringSync();
        expect(xml, contains('<background'));
        expect(xml, contains('<foreground'));
        expect(xml, contains('<monochrome'));
      }

      final lightColors = File(
        '${mobileRoot.path}/android/app/src/main/res/values/colors.xml',
      ).readAsStringSync();
      final darkColors = File(
        '${mobileRoot.path}/android/app/src/main/res/values-night/colors.xml',
      ).readAsStringSync();
      expect(lightColors, contains('splash_background'));
      expect(darkColors, contains('splash_background'));
      expect(darkColors, contains('#0B1017'));
    });

    test('Play Store 512x512 y PWA icons tienen dimensiones exactas', () {
      final expected = <String, (int, int)>{
        'assets/branding/play_store_512.png': (512, 512),
        'web/favicon.png': (48, 48),
        'web/icons/Icon-192.png': (192, 192),
        'web/icons/Icon-512.png': (512, 512),
        'web/icons/Icon-maskable-192.png': (192, 192),
        'web/icons/Icon-maskable-512.png': (512, 512),
        'web/icons/apple-touch-icon.png': (180, 180),
      };
      for (final entry in expected.entries) {
        final f = File('${mobileRoot.path}/${entry.key}');
        expect(f.existsSync(), isTrue, reason: 'Falta ${entry.key}');
        expect(_readPngDimensions(f), equals(entry.value), reason: entry.key);
      }
    });

    test('PWA manifest.json y index.html están configurados con marca MedNexo', () {
      final manifestFile = File('${mobileRoot.path}/web/manifest.json');
      final manifest =
          jsonDecode(manifestFile.readAsStringSync()) as Map<String, dynamic>;
      expect(manifest['short_name'], equals('MedNexo'));
      expect(manifest['theme_color'], equals('#0E7C86'));
      expect(manifest['display'], equals('standalone'));

      final icons = (manifest['icons'] as List).cast<Map<String, dynamic>>();
      final sizesAndPurpose =
          icons.map((i) => '${i['sizes']}:${i['purpose']}').toSet();
      expect(
        sizesAndPurpose,
        containsAll([
          '192x192:any',
          '512x512:any',
          '192x192:maskable',
          '512x512:maskable',
        ]),
      );

      final html =
          File('${mobileRoot.path}/web/index.html').readAsStringSync();
      expect(html, contains('apple-touch-icon.png'));
      expect(html, contains('#0E7C86'));
      expect(html, contains('#0B1017'));
      expect(html, contains('mednexo-splash'));
    });

    test('iOS AppIcon y LaunchImage existen y tienen Contents.json válidos', () {
      final appIconDir = Directory(
        '${mobileRoot.path}/ios/Runner/Assets.xcassets/AppIcon.appiconset',
      );
      final appIconJson = File('${appIconDir.path}/Contents.json');
      expect(appIconJson.existsSync(), isTrue);
      final parsed =
          jsonDecode(appIconJson.readAsStringSync()) as Map<String, dynamic>;
      final images = (parsed['images'] as List).cast<Map<String, dynamic>>();
      expect(images.length, greaterThanOrEqualTo(18));
      for (final item in images) {
        final file = File('${appIconDir.path}/${item['filename']}');
        expect(file.existsSync(), isTrue, reason: 'Falta ${item['filename']}');
      }
      final marketing = File('${appIconDir.path}/Icon-App-1024x1024@1x.png');
      expect(_readPngDimensions(marketing), equals((1024, 1024)));

      final launchJson = File(
        '${mobileRoot.path}/ios/Runner/Assets.xcassets/LaunchImage.imageset/Contents.json',
      );
      expect(launchJson.existsSync(), isTrue);
    });
  });

  group('Widgets de marca MedNexo (#155)', () {
    testWidgets('MedNexoBrandWordmark y diálogo Acerca de renderizan limpio', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(
            palette: MedNexoPalette.clinicalTeal,
            brightness: Brightness.light,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  const MedNexoBrandWordmark(showSubtitle: true),
                  ElevatedButton(
                    onPressed: () => showMedNexoAboutDialog(context),
                    child: const Text('Abrir Acerca de'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      expect(find.textContaining('MedNexo'), findsOneWidget);
      await tester.tap(find.text('Abrir Acerca de'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('mednexo_about_dialog')), findsOneWidget);
      expect(find.textContaining('Versión'), findsOneWidget);
      await tester.tap(find.text('Cerrar'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mednexo_about_dialog')), findsNothing);
    });
  });
}
