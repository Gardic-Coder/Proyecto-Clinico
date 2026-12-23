import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/web/web_shell.dart';

void main() {
  final mobileRoot = Directory.current;
  final repoRoot = mobileRoot.parent.parent;

  group('PWA Service Worker y cabeceras HTTPS (#249)', () {
    test('sw.js cachea solo app shell y excluye estrictamente /v1/ y PHI', () {
      final swFile = File('${mobileRoot.path}/web/sw.js');
      expect(swFile.existsSync(), isTrue);
      final sw = swFile.readAsStringSync();

      expect(sw, contains("url.pathname.startsWith('/v1/')"));
      expect(sw, contains("request.headers.has('Authorization')"));
      expect(sw, contains("cache: 'no-store'"));
      expect(sw, contains("cacheControl.includes('no-store')"));
      expect(sw, contains("cacheControl.includes('private')"));
      expect(sw, contains('CLEAR_ALL_CACHES'));
      expect(sw, isNot(contains('localStorage')));
    });

    test('headers PWA (web/_headers y Caddyfile.pwa.example) incluyen CSP, HSTS, CORP y no-store',
        () {
      for (final file in [
        File('${mobileRoot.path}/web/_headers'),
        File('${repoRoot.path}/infra/deploy/Caddyfile.pwa.example'),
      ]) {
        expect(file.existsSync(), isTrue, reason: 'Falta ${file.path}');
        final content = file.readAsStringSync();
        expect(content, contains('Strict-Transport-Security'));
        expect(content, contains('Content-Security-Policy'));
        expect(content, contains('Permissions-Policy'));
        expect(content, contains('Cross-Origin-Resource-Policy'));
        expect(content, contains('same-origin'));
        expect(content, contains('no-store'));
        expect(content, contains('/v1/*'));
      }
    });

    test('index.html registra sw.js, incluye safe areas iOS y aviso offline', () {
      final html = File('${mobileRoot.path}/web/index.html').readAsStringSync();
      expect(html, contains("serviceWorker.register('sw.js')"));
      expect(html, contains('viewport-fit=cover'));
      expect(html, contains('safe-area-inset-top'));
      expect(html, contains('apple-mobile-web-app-capable'));
      expect(html, contains('mednexo-offline-note'));
    });

    test('runbook PWA documenta despliegue, headers, SW, rollback y Safari iOS',
        () {
      final doc = File('${repoRoot.path}/docs/deploy/pwa-runbook.md');
      expect(doc.existsSync(), isTrue);
      final text = doc.readAsStringSync();
      expect(text, contains('flutter build web --release'));
      expect(text, contains('Rollback'));
      expect(text, contains('Safari iOS'));
      expect(text, contains('no-store'));
    });
  });

  group('MedNexoWebShell offline/online y rutas (#249)', () {
    testWidgets('muestra aviso claro cuando el shell carga sin conexión',
        (tester) async {
      await tester.pumpWidget(
        const MedNexoWebShell(
          isOnline: false,
          initialRoute: '/notes/demo',
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('pwa_cloud_requirement_banner')),
        findsOneWidget,
      );
      expect(
        find.textContaining('requiere conexión a la nube cifrada'),
        findsOneWidget,
      );
      expect(find.textContaining('Ruta activa: /notes/demo'), findsOneWidget);
    });
  });
}
