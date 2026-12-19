import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mednexo/ai/ai_settings.dart';
import 'package:mednexo/api/api_client.dart';
import 'package:mednexo/api/models.dart';
import 'package:mednexo/app/app.dart';
import 'package:mednexo/app/router/app_router.dart';
import 'package:mednexo/app/router/app_routes.dart';
import 'package:mednexo/app/state/navigation_state.dart';
import 'package:mednexo/app/state/session.dart';
import 'package:mednexo/platform/secure/keystore_secure_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

Session _fakeSession({User? user, bool restoring = false}) {
  return Session(
    initialUser: user,
    restoring: restoring,
    secureStore: InMemorySecureKeyValueStore(),
    client: ApiClient(
      httpClient: MockClient((req) async {
        if (req.url.path == '/v1/capabilities') {
          return http.Response(
            jsonEncode({
              'ocr': {'enabled': false, 'healthy': false},
              'asr': {'enabled': false, 'healthy': false},
              'deid': {'enabled': false, 'healthy': false},
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      }),
    ),
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('muestra indicador de carga mientras restaura sesión',
      (tester) async {
    final session = _fakeSession(restoring: true);
    final aiSettings = AiSettings();
    final navigation = NavigationState();
    addTearDown(() {
      session.dispose();
      aiSettings.dispose();
      navigation.dispose();
    });

    await tester.pumpWidget(
      MedNexoApp(
        session: session,
        aiSettings: aiSettings,
        navigation: navigation,
        autoInitializeStorage: false,
      ),
    );

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('usuario no autenticado aterriza en LoginScreen', (tester) async {
    final session = _fakeSession(restoring: false);
    final aiSettings = AiSettings();
    final navigation = NavigationState();
    addTearDown(() {
      session.dispose();
      aiSettings.dispose();
      navigation.dispose();
    });

    await tester.pumpWidget(
      MedNexoApp(
        session: session,
        aiSettings: aiSettings,
        navigation: navigation,
        autoInitializeStorage: false,
      ),
    );

    expect(find.text('MedNexo'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Entrar'), findsOneWidget);
  });

  testWidgets(
      'usuario autenticado ve el shell de 3 tabs (sin Calculadoras) y oculta IA por defecto',
      (tester) async {
    final session = _fakeSession(
      user: const User(id: 'u1', email: 'medico@mednexo.local'),
    );
    final aiSettings = AiSettings();
    final navigation = NavigationState();
    addTearDown(() {
      session.dispose();
      aiSettings.dispose();
      navigation.dispose();
    });

    await tester.pumpWidget(
      MedNexoApp(
        session: session,
        aiSettings: aiSettings,
        navigation: navigation,
        autoInitializeStorage: false,
      ),
    );

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationDestination), findsNWidgets(3));
    expect(find.text('Calculadoras'), findsNothing);
    expect(find.text('Notas clínicas locales'), findsOneWidget);
    expect(find.text('Funciones de IA'), findsNothing);

    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Plantillas'),
      ),
    );
    await tester.pump();
    expect(navigation.currentTab, AppTab.templates);
    expect(find.text('Plantillas clínicas'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Ajustes'),
      ),
    );
    await tester.pump();
    expect(navigation.currentTab, AppTab.settings);
    await tester.scrollUntilVisible(
      find.text('medico@mednexo.local'),
      250,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('medico@mednexo.local'), findsOneWidget);
    expect(find.text('Configuración de IA'), findsNothing);

    await tester.scrollUntilVisible(
      find.text('Cerrar sesión'),
      250,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cerrar sesión'));
    await tester.pumpAndSettle();
    expect(session.isAuthenticated, isFalse);
    expect(navigation.currentTab, AppTab.notes);
    expect(find.widgetWithText(FilledButton, 'Entrar'), findsOneWidget);
  });

  testWidgets(
      'con enableAiCapture activo, Notas abre menú IA (foto/audio) y navega por AppRouter',
      (tester) async {
    final session = _fakeSession(
      user: const User(id: 'u1', email: 'medico@mednexo.local'),
    );
    final aiSettings = AiSettings();
    final navigation = NavigationState();
    addTearDown(() {
      session.dispose();
      aiSettings.dispose();
      navigation.dispose();
    });

    await tester.pumpWidget(
      MedNexoApp(
        session: session,
        aiSettings: aiSettings,
        navigation: navigation,
        autoInitializeStorage: false,
        enableAiCapture: true,
      ),
    );

    expect(find.text('Funciones de IA'), findsOneWidget);
    await tester.tap(find.text('Funciones de IA'));
    await tester.pumpAndSettle();

    expect(find.text('Llenar plantilla desde foto'), findsOneWidget);
    expect(find.text('Llenar plantilla desde audio'), findsOneWidget);

    await tester.tap(find.text('Llenar plantilla desde audio'));
    await tester.pumpAndSettle();
    expect(find.text('Captura asistida'), findsOneWidget);
    expect(find.text('Grabar audio'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Notas clínicas locales'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Ajustes'),
      ),
    );
    await tester.pump();
    await tester.scrollUntilVisible(
      find.text('Configuración de IA'),
      250,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Configuración de IA'));
    await tester.pumpAndSettle();
    expect(find.text('Módulos del servidor'), findsOneWidget);
  });

  testWidgets('AppRouter maneja rutas desconocidas y argumentos faltantes',
      (tester) async {
    const router = AppRouter();

    await tester.pumpWidget(
      MaterialApp(
        key: const ValueKey('unknown-route'),
        onGenerateInitialRoutes: (_) => [
          router.onGenerateRoute(const RouteSettings(name: '/ruta-inexistente')),
        ],
        onGenerateRoute: router.onGenerateRoute,
      ),
    );
    expect(find.textContaining('Ruta no encontrada'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        key: const ValueKey('missing-args-route'),
        onGenerateInitialRoutes: (_) => [
          router.onGenerateRoute(const RouteSettings(name: AppRoutes.imageReview)),
        ],
        onGenerateRoute: router.onGenerateRoute,
      ),
    );
    expect(find.textContaining('Faltan los parámetros'), findsOneWidget);
  });
}
