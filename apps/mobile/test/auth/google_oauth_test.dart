import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mednexo/ai/ai_settings.dart';
import 'package:mednexo/api/api_client.dart';
import 'package:mednexo/app/app.dart';
import 'package:mednexo/app/state/navigation_state.dart';
import 'package:mednexo/app/state/session.dart';
import 'package:mednexo/design_system/design_system.dart';
import 'package:mednexo/features/auth/google_auth_client.dart';
import 'package:mednexo/privacy/privacy_settings.dart';
import 'package:mednexo/platform/secure/keystore_secure_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeGoogleAuthClient implements GoogleAuthClient {
  _FakeGoogleAuthClient({
    this.isConfigured = true,
    this.idToken = 'google-id-token-123',
    this.errorToThrow,
  });

  @override
  final bool isConfigured;

  final String idToken;
  Object? errorToThrow;
  String? lastNonce;
  int requestCalls = 0;
  int signOutCalls = 0;

  @override
  Future<String> requestIdToken({String? nonce}) async {
    requestCalls++;
    lastNonce = nonce;
    if (errorToThrow != null) {
      throw errorToThrow!;
    }
    return idToken;
  }

  @override
  Future<void> signOut() async {
    signOutCalls++;
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('ApiClient y Session — Google OAuth', () {
    test('loginWithGoogle envía id_token y guarda solo JWT propios en Keystore',
        () async {
      final secureStore = InMemorySecureKeyValueStore();
      final googleAuth = _FakeGoogleAuthClient(idToken: 'oidc-google-tok');
      Map<String, dynamic>? sentBody;

      final api = ApiClient(
        httpClient: MockClient((req) async {
          if (req.url.path == '/v1/auth/providers') {
            return http.Response(
              jsonEncode({'password': true, 'google': true, 'demo_mode': true}),
              200,
            );
          }
          if (req.url.path == '/v1/auth/oauth/google/challenge') {
            return http.Response(
              jsonEncode({
                'state': 'srv-state-1',
                'nonce': 'srv-nonce-1',
                'expires_in': 300,
              }),
              200,
            );
          }
          if (req.url.path == '/v1/auth/oauth/google') {
            sentBody = jsonDecode(req.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({
                'user': {
                  'id': 'u-google',
                  'email': 'tester@mednexo.local',
                  'has_password': false,
                },
                'tokens': {
                  'access_token': 'mednexo-acc-1',
                  'refresh_token': 'mednexo-ref-1',
                  'expires_in': 900,
                },
              }),
              200,
            );
          }
          if (req.url.path == '/v1/me') {
            return http.Response(
              jsonEncode({
                'id': 'u-google',
                'email': 'tester@mednexo.local',
                'has_password': false,
              }),
              200,
            );
          }
          if (req.url.path == '/v1/auth/logout') {
            return http.Response('', 204);
          }
          return http.Response('{}', 404);
        }),
      );

      final session = Session(
        client: api,
        secureStore: secureStore,
        googleAuth: googleAuth,
        restoring: false,
      );
      addTearDown(session.dispose);

      final providers = await session.fetchAuthProviders();
      expect(providers.google, isTrue);
      expect(providers.demoMode, isTrue);

      await session.loginWithGoogle();

      expect(googleAuth.lastNonce, 'srv-nonce-1');
      expect(sentBody?['id_token'], 'oidc-google-tok');
      expect(sentBody?['nonce'], 'srv-nonce-1');
      expect(sentBody?['state'], 'srv-state-1');
      expect((sentBody?['code_verifier'] as String?)?.length, greaterThanOrEqualTo(43));
      expect(session.isAuthenticated, isTrue);
      expect(session.user?.email, 'tester@mednexo.local');
      expect(session.user?.hasPassword, isFalse);
      expect(await secureStore.read('mednexo.access_token'), 'mednexo-acc-1');
      expect(await secureStore.read('mednexo.refresh_token'), 'mednexo-ref-1');

      await session.logout();
      expect(session.isAuthenticated, isFalse);
      expect(googleAuth.signOutCalls, 1);
      expect(await secureStore.read('mednexo.access_token'), isNull);
    });

    test('403 not_invited limpia la cuenta de Google seleccionada', () async {
      final googleAuth = _FakeGoogleAuthClient();
      final api = ApiClient(
        httpClient: MockClient((req) async {
          if (req.url.path == '/v1/auth/oauth/google/challenge') {
            return http.Response(
              jsonEncode({
                'state': 'srv-state-1',
                'nonce': 'srv-nonce-1',
                'expires_in': 300,
              }),
              200,
            );
          }
          if (req.url.path == '/v1/auth/oauth/google') {
            return http.Response(
              jsonEncode({
                'error': {
                  'code': 'not_invited',
                  'message': 'tu cuenta no está invitada a la demo cerrada',
                },
              }),
              403,
            );
          }
          return http.Response('{}', 404);
        }),
      );

      final session = Session(
        client: api,
        secureStore: InMemorySecureKeyValueStore(),
        googleAuth: googleAuth,
        restoring: false,
      );
      addTearDown(session.dispose);

      await expectLater(
        session.loginWithGoogle(),
        throwsA(
          isA<ApiException>().having((e) => e.code, 'code', 'not_invited'),
        ),
      );
      expect(session.isAuthenticated, isFalse);
      expect(googleAuth.signOutCalls, 1);
    });
  });

  group('LoginScreen — Botón Continuar con Google', () {
    testWidgets('oculta botón cuando google=false o no configurado',
        (tester) async {
      final session = Session(
        restoring: false,
        secureStore: InMemorySecureKeyValueStore(),
        googleAuth: _FakeGoogleAuthClient(isConfigured: true),
        client: ApiClient(
          httpClient: MockClient((req) async {
            if (req.url.path == '/v1/auth/providers') {
              return http.Response(
                jsonEncode(
                    {'password': true, 'google': false, 'demo_mode': true}),
                200,
              );
            }
            return http.Response('{}', 200);
          }),
        ),
      );
      final aiSettings = AiSettings();
      final navigation = NavigationState();
      final themeController = ThemeController(
        store: InMemoryThemePreferencesStore(),
      );
      final privacySettings = PrivacySettings(
        store: InMemoryPrivacyPreferencesStore(),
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

      expect(find.text('Continuar con Google'), findsNothing);
      expect(find.textContaining('Servidor:'), findsNothing);
    });

    test('mapGoogleSignInException distingue cancelación voluntaria vs fallo Credential Manager',
        () {
      final voluntary = GoogleSignInClient.mapGoogleSignInException(
        const GoogleSignInException(
          code: GoogleSignInExceptionCode.canceled,
          description: 'activity is cancelled by the user.',
        ),
      );
      expect(voluntary, isA<GoogleAuthCancelledException>());

      final configFail = GoogleSignInClient.mapGoogleSignInException(
        const GoogleSignInException(
          code: GoogleSignInExceptionCode.canceled,
          description: '[28444] Developer console is not set up correctly',
        ),
      );
      expect(configFail, isA<GoogleAuthException>());
      expect(configFail.toString(), contains('SHA-1'));

      final clientConfig = GoogleSignInClient.mapGoogleSignInException(
        const GoogleSignInException(
          code: GoogleSignInExceptionCode.clientConfigurationError,
          description: 'Invalid serverClientId',
        ),
      );
      expect(clientConfig, isA<GoogleAuthException>());
      expect(clientConfig.toString(), contains('Web Client ID'));
    });

    testWidgets(
        'muestra botón, maneja cancelación, 403 not_invited, 409 account_exists y login OK',
        (tester) async {
      var mode = 'cancel';
      final googleAuth = _FakeGoogleAuthClient(
        isConfigured: true,
        errorToThrow: const GoogleAuthCancelledException(),
      );

      final session = Session(
        restoring: false,
        secureStore: InMemorySecureKeyValueStore(),
        googleAuth: googleAuth,
        client: ApiClient(
          httpClient: MockClient((req) async {
            if (req.url.path == '/v1/auth/providers') {
              return http.Response(
                jsonEncode(
                    {'password': true, 'google': true, 'demo_mode': true}),
                200,
              );
            }
            if (req.url.path == '/v1/auth/oauth/google/challenge') {
            return http.Response(
              jsonEncode({
                'state': 'srv-state-1',
                'nonce': 'srv-nonce-1',
                'expires_in': 300,
              }),
              200,
            );
          }
          if (req.url.path == '/v1/auth/oauth/google') {
              if (mode == 'not_invited') {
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
              if (mode == 'account_exists') {
                return http.Response(
                  jsonEncode({
                    'error': {
                      'code': 'account_exists',
                      'message': 'ya existe con contraseña',
                    },
                  }),
                  409,
                );
              }
              return http.Response(
                jsonEncode({
                  'user': {
                    'id': 'u-ok',
                    'email': 'ok@mednexo.local',
                    'has_password': false,
                  },
                  'tokens': {
                    'access_token': 'acc-ok',
                    'refresh_token': 'ref-ok',
                    'expires_in': 900,
                  },
                }),
                200,
              );
            }
            if (req.url.path == '/v1/me') {
              return http.Response(
                jsonEncode({
                  'id': 'u-ok',
                  'email': 'ok@mednexo.local',
                  'has_password': false,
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
      final privacySettings = PrivacySettings(
        store: InMemoryPrivacyPreferencesStore(),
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

      expect(find.text('Continuar con Google'), findsOneWidget);

      // 1. Cancelación silenciosa (sin banner de error).
      await tester.ensureVisible(find.text('Continuar con Google'));
      await tester.tap(find.text('Continuar con Google'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.error_outline), findsNothing);

      // 2. 403 not_invited.
      googleAuth.errorToThrow = null;
      mode = 'not_invited';
      await tester.tap(find.text('Continuar con Google'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('aún no está habilitado para la beta cerrada'),
        findsOneWidget,
      );

      // 3. 409 account_exists.
      mode = 'account_exists';
      await tester.tap(find.text('Continuar con Google'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('inicia sesión con tu contraseña'),
        findsOneWidget,
      );

      // 4. Éxito -> entra a AppShell.
      mode = 'ok';
      await tester.tap(find.text('Continuar con Google'));
      await tester.pumpAndSettle();
      expect(session.isAuthenticated, isTrue);
      expect(find.text('Notas clínicas locales'), findsOneWidget);
    });
  });
}
