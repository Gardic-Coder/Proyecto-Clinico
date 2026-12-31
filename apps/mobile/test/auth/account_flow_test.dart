import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mednexo/ai/ai_settings.dart';
import 'package:mednexo/api/api_client.dart';
import 'package:mednexo/api/models.dart';
import 'package:mednexo/app/app.dart';
import 'package:mednexo/app/state/app_scope.dart';
import 'package:mednexo/app/state/navigation_state.dart';
import 'package:mednexo/app/state/session.dart';
import 'package:mednexo/design_system/design_system.dart';
import 'package:mednexo/features/auth/password_recovery_screen.dart';
import 'package:mednexo/privacy/privacy_settings.dart';
import 'package:mednexo/storage/local_storage_controller.dart';
import 'package:mednexo/platform/secure/keystore_secure_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SpyLocalStorageController extends LocalStorageController {
  _SpyLocalStorageController()
      : super(
          directoryProvider: () async => Directory.systemTemp,
          secureStore: InMemorySecureKeyValueStore(),
        );

  bool wipeCalled = false;

  @override
  Future<void> wipeAllLocalData({bool reinitialize = false}) async {
    wipeCalled = true;
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('ApiClient y Session — cambio de contraseña y borrado de cuenta', () {
    test('changePassword rota y persiste nuevos tokens en Keystore', () async {
      final secureStore = InMemorySecureKeyValueStore(
        initialValues: {
          'mednexo.access_token': 'acc-old',
          'mednexo.refresh_token': 'ref-old',
        },
      );
      Map<String, dynamic>? sentBody;

      final api = ApiClient(
        httpClient: MockClient((req) async {
          if (req.url.path == '/v1/auth/change-password' &&
              req.method == 'POST') {
            sentBody = jsonDecode(req.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({
                'tokens': {
                  'access_token': 'acc-new',
                  'refresh_token': 'ref-new',
                  'token_type': 'Bearer',
                  'expires_in': 900,
                },
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        }),
      )..restore(accessToken: 'acc-old', refreshToken: 'ref-old');

      final session = Session(
        client: api,
        secureStore: secureStore,
        initialUser: const User(id: 'u1', email: 'medico@mednexo.local'),
      );
      addTearDown(session.dispose);

      await session.changePassword(
        currentPassword: 'actual-segura-123',
        newPassword: 'nueva-segura-456',
      );

      expect(sentBody, {
        'current_password': 'actual-segura-123',
        'new_password': 'nueva-segura-456',
      });
      expect(await secureStore.read('mednexo.access_token'), 'acc-new');
      expect(await secureStore.read('mednexo.refresh_token'), 'ref-new');
      expect(session.isAuthenticated, isTrue);
    });

    test(
        'changePassword con 401 invalid_credentials NO dispara /v1/auth/refresh',
        () async {
      var refreshCalls = 0;
      final api = ApiClient(
        httpClient: MockClient((req) async {
          if (req.url.path == '/v1/auth/refresh') {
            refreshCalls++;
            return http.Response('{}', 200);
          }
          if (req.url.path == '/v1/auth/change-password') {
            return http.Response(
              jsonEncode({
                'error': {
                  'code': 'invalid_credentials',
                  'message': 'la contraseña actual es incorrecta',
                },
              }),
              401,
            );
          }
          return http.Response('{}', 404);
        }),
      )..restore(accessToken: 'acc-1', refreshToken: 'ref-1');

      final session = Session(
        client: api,
        secureStore: InMemorySecureKeyValueStore(),
        initialUser: const User(id: 'u1', email: 'medico@mednexo.local'),
      );
      addTearDown(session.dispose);

      await expectLater(
        session.changePassword(
          currentPassword: 'incorrecta',
          newPassword: 'nueva-segura-456',
        ),
        throwsA(
          isA<ApiException>()
              .having((e) => e.code, 'code', 'invalid_credentials'),
        ),
      );
      expect(refreshCalls, 0);
    });

    test('deleteAccount envía DELETE /v1/me y limpia sesión y Keystore',
        () async {
      final secureStore = InMemorySecureKeyValueStore(
        initialValues: {
          'mednexo.access_token': 'acc-1',
          'mednexo.refresh_token': 'ref-1',
        },
      );
      Map<String, dynamic>? sentBody;

      final api = ApiClient(
        httpClient: MockClient((req) async {
          if (req.url.path == '/v1/me' && req.method == 'DELETE') {
            sentBody = jsonDecode(req.body) as Map<String, dynamic>;
            return http.Response('', 204);
          }
          return http.Response('{}', 404);
        }),
      )..restore(accessToken: 'acc-1', refreshToken: 'ref-1');

      final session = Session(
        client: api,
        secureStore: secureStore,
        initialUser: const User(id: 'u1', email: 'medico@mednexo.local'),
      );
      addTearDown(session.dispose);

      await session.deleteAccount(password: 'clave-actual-123');

      expect(sentBody, {'password': 'clave-actual-123'});
      expect(session.isAuthenticated, isFalse);
      expect(session.email, isNull);
      expect(await secureStore.read('mednexo.access_token'), isNull);
      expect(await secureStore.read('mednexo.refresh_token'), isNull);
    });

    test(
        'deleteAccount con 401 invalid_credentials mantiene sesión intacta y sin refresh',
        () async {
      var refreshCalls = 0;
      final secureStore = InMemorySecureKeyValueStore(
        initialValues: {
          'mednexo.access_token': 'acc-1',
          'mednexo.refresh_token': 'ref-1',
        },
      );

      final api = ApiClient(
        httpClient: MockClient((req) async {
          if (req.url.path == '/v1/auth/refresh') {
            refreshCalls++;
            return http.Response('{}', 200);
          }
          if (req.url.path == '/v1/me' && req.method == 'DELETE') {
            return http.Response(
              jsonEncode({
                'error': {
                  'code': 'invalid_credentials',
                  'message': 'contraseña incorrecta',
                },
              }),
              401,
            );
          }
          return http.Response('{}', 404);
        }),
      )..restore(accessToken: 'acc-1', refreshToken: 'ref-1');

      final session = Session(
        client: api,
        secureStore: secureStore,
        initialUser: const User(id: 'u1', email: 'medico@mednexo.local'),
      );
      addTearDown(session.dispose);

      await expectLater(
        session.deleteAccount(password: 'mala-clave'),
        throwsA(
          isA<ApiException>()
              .having((e) => e.code, 'code', 'invalid_credentials'),
        ),
      );
      expect(refreshCalls, 0);
      expect(session.isAuthenticated, isTrue);
      expect(await secureStore.read('mednexo.refresh_token'), 'ref-1');
    });
  });

  group('Flujos de UI — Auth y Gestión de cuenta', () {
    testWidgets(
        'Login navega a Registro (con confirmación y 403 not_invited) y a Recuperación',
        (tester) async {
      var attempt = 0;
      final session = Session(
        restoring: false,
        secureStore: InMemorySecureKeyValueStore(),
        client: ApiClient(
          httpClient: MockClient((req) async {
            if (req.url.path == '/v1/auth/register') {
              attempt++;
              if (attempt == 1) {
                return http.Response(
                  jsonEncode({
                    'error': {
                      'code': 'not_invited',
                      'message': 'no invitado',
                    },
                  }),
                  403,
                );
              }
              return http.Response(
                jsonEncode({
                  'user': {
                    'id': 'u2',
                    'email': 'nuevo@mednexo.local',
                    'has_password': true,
                  },
                  'tokens': {
                    'access_token': 'acc-new',
                    'refresh_token': 'ref-new',
                    'expires_in': 900,
                  },
                }),
                201,
              );
            }
            if (req.url.path == '/v1/me') {
              return http.Response(
                jsonEncode({
                  'id': 'u2',
                  'email': 'nuevo@mednexo.local',
                  'has_password': true,
                }),
                200,
              );
            }
            return http.Response('{}', 404);
          }),
        ),
      );
      final aiSettings = AiSettings();
      final navigation = NavigationState();
      final themeController = ThemeController(
        store: InMemoryThemePreferencesStore(),
      );
      addTearDown(() {
        session.dispose();
        aiSettings.dispose();
        navigation.dispose();
        themeController.dispose();
      });

      await tester.pumpWidget(
        MedNexoApp(
          session: session,
          aiSettings: aiSettings,
          navigation: navigation,
          themeController: themeController,
          autoInitializeStorage: false,
        ),
      );

      // 1. Recuperación de contraseña (modo próximamente por defecto).
      await tester.tap(find.text('¿Olvidaste tu contraseña?'));
      await tester.pumpAndSettle();
      expect(find.text('Disponible próximamente'), findsOneWidget);
      expect(find.text('Recuperación próximamente'), findsOneWidget);
      await tester.ensureVisible(find.text('Volver a iniciar sesión'));
      await tester.tap(find.text('Volver a iniciar sesión'));
      await tester.pumpAndSettle();

      // 2. Registro con validación de contraseñas no coincidentes.
      await tester.tap(find.text('Crear una cuenta nueva'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Correo'),
        'nuevo@mednexo.local',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Contraseña'),
        'clave-segura-123',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Confirmar contraseña'),
        'otra-clave-999',
      );
      await tester.ensureVisible(
        find.widgetWithText(FilledButton, 'Crear cuenta'),
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Crear cuenta'));
      await tester.pump();
      expect(find.text('Las contraseñas no coinciden'), findsOneWidget);

      // 3. Corregir confirmación -> 403 not_invited -> luego 201 éxito.
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Confirmar contraseña'),
        'clave-segura-123',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Crear cuenta'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('aún no está habilitado para la beta cerrada'),
        findsOneWidget,
      );

      await tester.tap(find.widgetWithText(FilledButton, 'Crear cuenta'));
      await tester.pumpAndSettle();
      expect(session.isAuthenticated, isTrue);
      expect(find.text('Notas clínicas locales'), findsOneWidget);
    });

    testWidgets(
        'PasswordRecoveryScreen conectada al contrato v1 cuando enablePasswordRecovery=true',
        (tester) async {
      Map<String, dynamic>? requested;
      Map<String, dynamic>? confirmed;

      final session = Session(
        restoring: false,
        secureStore: InMemorySecureKeyValueStore(),
        client: ApiClient(
          httpClient: MockClient((req) async {
            if (req.url.path == '/v1/auth/password-reset/request') {
              requested = jsonDecode(req.body) as Map<String, dynamic>;
              return http.Response(
                jsonEncode({
                  'accepted': true,
                  'expires_in_seconds': 1800,
                  'message': 'Revisa tu correo para continuar.',
                }),
                202,
              );
            }
            if (req.url.path == '/v1/auth/password-reset/confirm') {
              confirmed = jsonDecode(req.body) as Map<String, dynamic>;
              return http.Response(jsonEncode({'reset': true}), 200);
            }
            return http.Response('{}', 404);
          }),
        ),
      );
      addTearDown(session.dispose);

      await tester.pumpWidget(
        SessionScope(
          session: session,
          child: const MaterialApp(
            home: PasswordRecoveryScreen(enablePasswordRecovery: true),
          ),
        ),
      );

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Correo registrado'),
        'medico@mednexo.local',
      );
      await tester.tap(find.text('Enviar token de recuperación'));
      await tester.pumpAndSettle();

      expect(requested, {'email': 'medico@mednexo.local'});
      expect(find.text('Revisa tu correo para continuar.'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Token de recuperación'),
        '123456',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Nueva contraseña'),
        'nueva-clave-segura',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Confirmar nueva contraseña'),
        'nueva-clave-segura',
      );
      await tester.ensureVisible(find.text('Restablecer contraseña'));
      await tester.tap(find.text('Restablecer contraseña'));
      await tester.pumpAndSettle();

      expect(confirmed, {
        'email': 'medico@mednexo.local',
        'token': '123456',
        'new_password': 'nueva-clave-segura',
      });
      expect(find.text('Contraseña restablecida'), findsOneWidget);
    });

    testWidgets(
        'PasswordRecoveryScreen se habilita automáticamente si /v1/auth/providers anuncia password_reset=true',
        (tester) async {
      var requested = false;
      final session = Session(
        restoring: false,
        secureStore: InMemorySecureKeyValueStore(),
        client: ApiClient(
          httpClient: MockClient((req) async {
            if (req.url.path == '/v1/auth/providers') {
              return http.Response(
                jsonEncode({
                  'password': true,
                  'google': true,
                  'password_reset': true,
                  'demo_mode': false,
                }),
                200,
              );
            }
            if (req.url.path == '/v1/auth/password-reset/request') {
              requested = true;
              return http.Response(
                jsonEncode({
                  'accepted': true,
                  'expires_in_seconds': 1800,
                  'message': 'Token enviado.',
                }),
                202,
              );
            }
            return http.Response('{}', 404);
          }),
        ),
      );
      addTearDown(session.dispose);

      await tester.pumpWidget(
        SessionScope(
          session: session,
          child: const MaterialApp(
            home: PasswordRecoveryScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Disponible próximamente'), findsNothing);
      expect(find.text('Enviar token de recuperación'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Correo registrado'),
        'medico@mednexo.local',
      );
      await tester.tap(find.text('Enviar token de recuperación'));
      await tester.pumpAndSettle();

      expect(requested, isTrue);
      expect(find.text('Token enviado.'), findsOneWidget);
    });

    testWidgets(
        'Ajustes -> Cuenta -> Cambiar contraseña y Eliminar cuenta con limpieza local',
        (tester) async {
      final spyStorage = _SpyLocalStorageController();
      var passwordChanged = false;
      var accountDeleted = false;

      final api = ApiClient(
        httpClient: MockClient((req) async {
          if (req.url.path == '/v1/auth/change-password') {
            passwordChanged = true;
            return http.Response(
              jsonEncode({
                'tokens': {
                  'access_token': 'acc-rotated',
                  'refresh_token': 'ref-rotated',
                  'expires_in': 900,
                },
              }),
              200,
            );
          }
          if (req.url.path == '/v1/me' && req.method == 'DELETE') {
            accountDeleted = true;
            return http.Response('', 204);
          }
          return http.Response('{}', 404);
        }),
      )..restore(accessToken: 'acc-1', refreshToken: 'ref-1');

      final session = Session(
        client: api,
        secureStore: InMemorySecureKeyValueStore(),
        initialUser: User(
          id: 'u1',
          email: 'medico@mednexo.local',
          hasPassword: true,
          createdAt: DateTime.utc(2026, 12, 1),
        ),
      );
      final aiSettings = AiSettings();
      final navigation = NavigationState()..selectTab(AppTab.settings);
      final themeController = ThemeController(
        store: InMemoryThemePreferencesStore(),
      );
      final privacySettings = PrivacySettings(
        store: InMemoryPrivacyPreferencesStore(),
        initialOnboardingCompleted: true,
      );
      addTearDown(() {
        session.dispose();
        aiSettings.dispose();
        navigation.dispose();
        themeController.dispose();
        privacySettings.dispose();
        spyStorage.dispose();
      });

      await tester.pumpWidget(
        MedNexoApp(
          session: session,
          aiSettings: aiSettings,
          navigation: navigation,
          themeController: themeController,
          privacySettings: privacySettings,
          storage: spyStorage,
          autoInitializeStorage: false,
        ),
      );
      await tester.pumpAndSettle();

      // Abrir Cuenta desde Ajustes.
      await tester.scrollUntilVisible(find.text('medico@mednexo.local'), 200);
      await tester.tap(find.text('medico@mednexo.local'));
      await tester.pumpAndSettle();
      expect(find.text('Acceso con correo y contraseña'), findsOneWidget);
      expect(find.text('Cambiar contraseña'), findsOneWidget);
      expect(find.text('Eliminar cuenta'), findsOneWidget);

      // Cambiar contraseña.
      await tester.tap(find.text('Cambiar contraseña'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Contraseña actual'),
        'clave-actual-123',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Nueva contraseña'),
        'clave-nueva-4567',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Confirmar nueva contraseña'),
        'clave-nueva-4567',
      );
      await tester.ensureVisible(find.text('Guardar nueva contraseña'));
      await tester.tap(find.text('Guardar nueva contraseña'));
      await tester.pumpAndSettle();
      expect(passwordChanged, isTrue);

      // Eliminar cuenta con borrado local activado por defecto.
      await tester.ensureVisible(find.text('Eliminar cuenta'));
      await tester.tap(find.text('Eliminar cuenta'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Contraseña actual'),
        'clave-nueva-4567',
      );
      await tester.ensureVisible(find.text('Eliminar mi cuenta'));
      await tester.tap(find.text('Eliminar mi cuenta'));
      await tester.pumpAndSettle();

      expect(find.text('¿Eliminar cuenta permanentemente?'), findsOneWidget);
      await tester.tap(find.text('Eliminar definitivamente'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));

      expect(accountDeleted, isTrue);
      expect(spyStorage.wipeCalled, isTrue);
      expect(session.isAuthenticated, isFalse);
      expect(find.widgetWithText(FilledButton, 'Entrar'), findsOneWidget);
    });

    testWidgets(
        'Cuenta OAuth-only (hasPassword=false) oculta cambio de clave y pide DELETE',
        (tester) async {
      Map<String, dynamic>? deleteBody;
      final api = ApiClient(
        httpClient: MockClient((req) async {
          if (req.url.path == '/v1/me' && req.method == 'DELETE') {
            deleteBody = jsonDecode(req.body) as Map<String, dynamic>;
            return http.Response('', 204);
          }
          return http.Response('{}', 404);
        }),
      )..restore(accessToken: 'acc-1', refreshToken: 'ref-1');

      final session = Session(
        client: api,
        secureStore: InMemorySecureKeyValueStore(),
        initialUser: const User(
          id: 'u-oauth',
          email: 'google@mednexo.local',
          hasPassword: false,
        ),
      );
      final aiSettings = AiSettings();
      final navigation = NavigationState()..selectTab(AppTab.settings);
      final themeController = ThemeController(
        store: InMemoryThemePreferencesStore(),
      );
      final privacySettings = PrivacySettings(
        store: InMemoryPrivacyPreferencesStore(),
        initialOnboardingCompleted: true,
      );
      addTearDown(() {
        session.dispose();
        aiSettings.dispose();
        navigation.dispose();
        themeController.dispose();
        privacySettings.dispose();
      });

      await tester.pumpWidget(
        MedNexoApp(
          session: session,
          aiSettings: aiSettings,
          navigation: navigation,
          themeController: themeController,
          privacySettings: privacySettings,
          autoInitializeStorage: false,
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(find.text('google@mednexo.local'), 200);
      await tester.tap(find.text('google@mednexo.local'));
      await tester.pumpAndSettle();
      expect(find.text('Acceso con proveedor externo'), findsOneWidget);
      expect(find.text('Cambiar contraseña'), findsNothing);

      await tester.ensureVisible(find.text('Eliminar cuenta'));
      await tester.tap(find.text('Eliminar cuenta'));
      await tester.pumpAndSettle();
      expect(find.text('Escribe DELETE'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Escribe DELETE'),
        'DELETE',
      );
      await tester.ensureVisible(find.text('Eliminar mi cuenta'));
      await tester.tap(find.text('Eliminar mi cuenta'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Eliminar definitivamente'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));

      expect(deleteBody, {'confirm': 'DELETE'});
      expect(session.isAuthenticated, isFalse);
    });
  });
}
