import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/platform/secure/pwa_web_session.dart';

void main() {
  group('PwaWebSessionManager (#256)', () {
    test('mantiene access token en RAM, extrae CSRF y genera cabeceras PWA', () {
      var now = DateTime.utc(2026, 12, 24, 10, 0, 0);
      final mgr = PwaWebSessionManager(
        inactivityTimeout: const Duration(minutes: 15),
        clock: () => now,
      );
      addTearDown(mgr.dispose);

      mgr.setAccessToken('jwt-ram-only-token');
      expect(mgr.hasActiveToken, isTrue);
      expect(mgr.isIdleExpired(), isFalse);

      final csrf = PwaWebSessionManager.extractCsrfCookie(
        'other=1; mednexo_csrf=csrf_abc_1234567890; theme=dark',
      );
      expect(csrf, 'csrf_abc_1234567890');

      final headers = mgr.buildHeaders(csrfToken: csrf);
      expect(headers['X-Client-Platform'], 'pwa');
      expect(headers['Authorization'], 'Bearer jwt-ram-only-token');
      expect(headers['X-CSRF-Token'], 'csrf_abc_1234567890');

      now = now.add(const Duration(minutes: 16));
      expect(mgr.isIdleExpired(), isTrue);

      mgr.clear();
      expect(mgr.hasActiveToken, isFalse);
      expect(mgr.accessToken, isNull);
    });

    test('expira automáticamente en memoria tras timeout por inactividad', () async {
      var timedOut = false;
      final mgr = PwaWebSessionManager(
        inactivityTimeout: const Duration(milliseconds: 40),
        onInactivityTimeout: () => timedOut = true,
      );
      addTearDown(mgr.dispose);

      mgr.setAccessToken('jwt-ephemeral');
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(timedOut, isTrue);
      expect(mgr.hasActiveToken, isFalse);
    });
  });
}
