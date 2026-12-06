import 'dart:convert';
import 'dart:io';

import 'package:mednexo/api/api_client.dart';
import 'package:mednexo/app/state/app_scope.dart';
import 'package:mednexo/app/state/session.dart';
import 'package:mednexo/features/auth/login_screen.dart';
import 'package:mednexo/platform/secure/keystore_secure_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Widget harness(Session session) {
    return SessionScope(
      session: session,
      child: const MaterialApp(home: LoginScreen()),
    );
  }

  testWidgets('muestra los campos de acceso', (tester) async {
    final session = Session(client: ApiClient(httpClient: MockClient((_) async {
      return http.Response('{}', 500);
    })));

    await tester.pumpWidget(harness(session));

    expect(find.text('MedNexo'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Correo'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Contraseña'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Entrar'), findsOneWidget);
    expect(find.textContaining('Servidor:'), findsNothing);
  });

  testWidgets('muestra selector de servidor solo cuando allowServerOverride=true',
      (tester) async {
    final session = Session(client: ApiClient(httpClient: MockClient((_) async {
      return http.Response('{}', 500);
    })));

    await tester.pumpWidget(
      SessionScope(
        session: session,
        child: const MaterialApp(
          home: LoginScreen(allowServerOverride: true),
        ),
      ),
    );

    expect(find.textContaining('Servidor:'), findsOneWidget);
  });

  testWidgets('valida correo y contraseña antes de llamar a la API',
      (tester) async {
    var calls = 0;
    final session = Session(client: ApiClient(httpClient: MockClient((_) async {
      calls++;
      return http.Response('{}', 500);
    })));

    await tester.pumpWidget(harness(session));
    await tester.tap(find.widgetWithText(FilledButton, 'Entrar'));
    await tester.pump();

    expect(find.text('Correo inválido'), findsOneWidget);
    expect(find.text('Mínimo 10 caracteres'), findsOneWidget);
    expect(calls, 0);
  });

  testWidgets('muestra error legible cuando falla la red al iniciar sesión',
      (tester) async {
    final session = Session(client: ApiClient(httpClient: MockClient((_) async {
      throw const SocketException('unreachable');
    })));

    await tester.pumpWidget(harness(session));
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Correo'),
      'medico@mednexo.local',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Contraseña'),
      'clave-segura-123',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Entrar'));
    await tester.pumpAndSettle();

    expect(find.textContaining('No se pudo conectar al servidor'), findsOneWidget);
  });

  test('Session.restore finaliza sin colgarse ante error de red', () async {
    final secureStore = InMemorySecureKeyValueStore(
      initialValues: {
        'mednexo.access_token': 'acc-1',
        'mednexo.refresh_token': 'ref-1',
      },
    );
    SharedPreferences.setMockInitialValues({
      'mednexo.email': 'medico@mednexo.local',
    });
    final session = Session(
      secureStore: secureStore,
      client: ApiClient(httpClient: MockClient((_) async {
        throw const SocketException('offline');
      })),
    );

    await session.restore();

    expect(session.isRestoring, isFalse);
    expect(session.isAuthenticated, isFalse);
    expect(session.error, contains('No se pudo conectar al servidor'));
  });

  test('Session.restore descarta una URL persistida inválida', () async {
    SharedPreferences.setMockInitialValues({
      'mednexo.server_url': 'https://evil.example.com',
    });
    final session = Session(
      secureStore: InMemorySecureKeyValueStore(),
      client: ApiClient(httpClient: MockClient((_) async {
        return http.Response('{}', 500);
      })),
    );

    await session.restore();

    expect(session.serverUrl, 'https://mednexo-api.gardic-coder.dev');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('mednexo.server_url'), isNull);
  });

  test('Session.restore conserva una URL válida guardada', () async {
    SharedPreferences.setMockInitialValues({
      'mednexo.server_url': 'https://mednexo-api.gardic-coder.dev/',
    });
    final session = Session(
      secureStore: InMemorySecureKeyValueStore(),
      client: ApiClient(httpClient: MockClient((_) async {
        return http.Response('{}', 500);
      })),
    );

    await session.restore();

    expect(session.serverUrl, 'https://mednexo-api.gardic-coder.dev');
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getString('mednexo.server_url'),
      'https://mednexo-api.gardic-coder.dev',
    );
  });

  test('updateServerUrl rechaza http y no persiste nada', () async {
    SharedPreferences.setMockInitialValues({});
    final session = Session(
      client: ApiClient(httpClient: MockClient((_) async {
        return http.Response('{}', 500);
      })),
    );

    await expectLater(
      session.updateServerUrl('http://192.168.1.10:8080'),
      throwsFormatException,
    );

    expect(session.serverUrl, 'https://mednexo-api.gardic-coder.dev');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('mednexo.server_url'), isNull);
  });

  test('los errores de red no filtran credenciales ni rutas', () async {
    final session = Session(client: ApiClient(httpClient: MockClient((_) async {
      throw const SocketException('offline');
    })));

    try {
      await session.api.healthCheck();
      fail('debía lanzar ApiException');
    } on ApiException catch (e) {
      expect(e.message, contains('https://mednexo-api.gardic-coder.dev'));
      expect(e.message, isNot(contains('@')));
      expect(e.message, isNot(contains('/v1')));
    }
  });

  test('Session persiste el refresh token en Keystore cuando se rota',
      () async {
    final secureStore = InMemorySecureKeyValueStore(
      initialValues: {
        'mednexo.access_token': 'old-acc',
        'mednexo.refresh_token': 'old-ref',
      },
    );
    SharedPreferences.setMockInitialValues({
      'mednexo.email': 'medico@mednexo.local',
    });

    var meAttempts = 0;
    final session = Session(
      secureStore: secureStore,
      client: ApiClient(httpClient: MockClient((req) async {
        if (req.url.path == '/v1/me') {
          meAttempts++;
          if (meAttempts == 1) {
            return http.Response('{}', 401);
          }
          return http.Response(
            jsonEncode({'id': 'u1', 'email': 'medico@mednexo.local'}),
            200,
          );
        }
        if (req.url.path == '/v1/auth/refresh') {
          return http.Response(
            jsonEncode({
              'access_token': 'new-acc',
              'refresh_token': 'new-ref',
              'expires_in': 900,
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      })),
    );

    await session.restore();

    expect(session.isAuthenticated, isTrue);
    expect(await secureStore.read('mednexo.access_token'), 'new-acc');
    expect(await secureStore.read('mednexo.refresh_token'), 'new-ref');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('mednexo.access_token'), isNull);
    expect(prefs.getString('mednexo.refresh_token'), isNull);
  });
}
