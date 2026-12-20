import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/api/server_url.dart';

void main() {
  group('ServerUrl.validate en release (allowInsecure: false)', () {
    test('acepta el dominio de producción por HTTPS', () {
      expect(
        ServerUrl.validate(
          'https://mednexo-api.gardic-coder.dev',
          allowInsecure: false,
        ),
        'https://mednexo-api.gardic-coder.dev',
      );
    });

    test('normaliza barras finales y el puerto 443', () {
      expect(
        ServerUrl.validate(
          '  https://mednexo-api.gardic-coder.dev///  ',
          allowInsecure: false,
        ),
        'https://mednexo-api.gardic-coder.dev',
      );
      expect(
        ServerUrl.validate(
          'https://mednexo-api.gardic-coder.dev:443',
          allowInsecure: false,
        ),
        'https://mednexo-api.gardic-coder.dev',
      );
    });

    test('rechaza http incluso contra el host de producción', () {
      expect(
        ServerUrl.validate(
          'http://mednexo-api.gardic-coder.dev',
          allowInsecure: false,
        ),
        isNull,
      );
    });

    test('rechaza hosts ajenos, subdominios y sufijos parecidos', () {
      for (final url in [
        'https://evil.example.com',
        'https://mednexo-api.gardic-coder.dev.evil.com',
        'https://api.mednexo-api.gardic-coder.dev',
        'https://mednexo-api.gardic-coder.dev@evil.com',
      ]) {
        expect(
          ServerUrl.validate(url, allowInsecure: false),
          isNull,
          reason: url,
        );
      }
    });

    test('rechaza credenciales, query, fragment y path', () {
      for (final url in [
        'https://user:pass@mednexo-api.gardic-coder.dev',
        'https://mednexo-api.gardic-coder.dev?token=abc',
        'https://mednexo-api.gardic-coder.dev#fragment',
        'https://mednexo-api.gardic-coder.dev/v1',
      ]) {
        expect(
          ServerUrl.validate(url, allowInsecure: false),
          isNull,
          reason: url,
        );
      }
    });

    test('rechaza esquemas no HTTP(S) y cadenas vacías', () {
      for (final url in [
        'ftp://mednexo-api.gardic-coder.dev',
        'ws://mednexo-api.gardic-coder.dev',
        'mednexo-api.gardic-coder.dev',
        '',
        '   ',
      ]) {
        expect(
          ServerUrl.validate(url, allowInsecure: false),
          isNull,
          reason: url,
        );
      }
    });
  });

  group('ServerUrl.validate en debug (allowInsecure: true)', () {
    test('acepta hosts locales por HTTP con puerto', () {
      expect(
        ServerUrl.validate('http://10.0.2.2:8080', allowInsecure: true),
        'http://10.0.2.2:8080',
      );
      expect(
        ServerUrl.validate('http://localhost:8080/', allowInsecure: true),
        'http://localhost:8080',
      );
      expect(
        ServerUrl.validate('http://127.0.0.1:8080', allowInsecure: true),
        'http://127.0.0.1:8080',
      );
      expect(
        ServerUrl.validate('http://[::1]:8080', allowInsecure: true),
        'http://[::1]:8080',
      );
    });

    test('rechaza IPs LAN que no son localhost/emulador', () {
      expect(
        ServerUrl.validate('http://192.168.1.10:8080', allowInsecure: true),
        isNull,
      );
      expect(
        ServerUrl.validate('http://172.20.0.5:8080', allowInsecure: true),
        isNull,
      );
    });

    test('sigue aceptando producción por HTTPS', () {
      expect(
        ServerUrl.validate(
          'https://mednexo-api.gardic-coder.dev',
          allowInsecure: true,
        ),
        'https://mednexo-api.gardic-coder.dev',
      );
    });

    test('rechaza http contra un host ajeno aunque sea debug', () {
      expect(
        ServerUrl.validate('http://evil.example.com:8080', allowInsecure: true),
        isNull,
      );
    });
  });

  group('ServerUrl.normalize y resolveOrDefault', () {
    test('normalize lanza FormatException sin repetir la entrada', () {
      const raw = 'http://user:secreto@evil.example.com:8080';
      try {
        ServerUrl.normalize(raw, allowInsecure: false);
        fail('debía lanzar FormatException');
      } on FormatException catch (e) {
        expect(e.message, isNot(contains('secreto')));
        expect(e.message, isNot(contains('evil')));
      }
    });

    test('resolveOrDefault cae a producción si la URL es inválida', () {
      expect(
        ServerUrl.resolveOrDefault(
          'http://evil.example.com',
          allowInsecure: false,
        ),
        ServerUrl.productionBaseUrl,
      );
      expect(
        ServerUrl.resolveOrDefault(
          'https://evil.example.com',
          allowInsecure: false,
        ),
        ServerUrl.productionBaseUrl,
      );
    });

    test('resolveOrDefault conserva una URL válida', () {
      expect(
        ServerUrl.resolveOrDefault(
          'https://mednexo-api.gardic-coder.dev/',
          allowInsecure: false,
        ),
        'https://mednexo-api.gardic-coder.dev',
      );
    });
  });

  group('ServerUrl.safeOrigin', () {
    test('oculta credenciales, path, query y fragment', () {
      final uri = Uri.parse(
        'https://user:secreto@mednexo-api.gardic-coder.dev/v1/auth?token=abc#x',
      );
      expect(ServerUrl.safeOrigin(uri), 'https://mednexo-api.gardic-coder.dev');
    });

    test('conserva un puerto no estándar', () {
      final uri = Uri.parse('http://10.0.2.2:8080/healthz');
      expect(ServerUrl.safeOrigin(uri), 'http://10.0.2.2:8080');
    });
  });
}
