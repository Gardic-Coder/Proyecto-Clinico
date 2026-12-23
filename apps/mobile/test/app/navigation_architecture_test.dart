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

Session _testSession() {
  return Session(
    initialUser: const User(id: 'u1', email: 'medico@mednexo.local'),
    restoring: false,
    secureStore: InMemorySecureKeyValueStore(),
    client: ApiClient(
      httpClient: MockClient((_) async => http.Response('{}', 200)),
    ),
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('NavigationState: persistencia, filtros y back predecible (#156)', () {
    test('persiste y restaura el último tab usado en SharedPreferences',
        () async {
      final nav1 = NavigationState();
      nav1.selectTab(AppTab.templates);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      nav1.dispose();

      final nav2 = NavigationState();
      await nav2.load();
      expect(nav2.currentTab, AppTab.templates);
      nav2.dispose();
    });

    test('preserva búsqueda y scroll por tab al cambiar y limpia en reset', () {
      final nav = NavigationState(persistLastTab: false);
      nav.setSearchQueryFor(AppTab.notes, 'fiebre');
      nav.setScrollOffsetFor(AppTab.notes, 240.0);
      nav.selectTab(AppTab.templates);
      nav.setSearchQueryFor(AppTab.templates, 'soap');

      expect(nav.searchQueryFor(AppTab.notes), 'fiebre');
      expect(nav.scrollOffsetFor(AppTab.notes), 240.0);
      expect(nav.searchQueryFor(AppTab.templates), 'soap');

      nav.reset();
      expect(nav.currentTab, AppTab.notes);
      expect(nav.searchQueryFor(AppTab.notes), isEmpty);
      expect(nav.scrollOffsetFor(AppTab.notes), 0.0);
      nav.dispose();
    });

    test('handleBack recorre historial de tabs y nunca sale desde un tab secundario',
        () {
      final nav = NavigationState(persistLastTab: false);
      nav.selectTab(AppTab.templates);
      nav.selectTab(AppTab.settings);

      // Settings -> Templates
      expect(nav.handleBack(), isTrue);
      expect(nav.currentTab, AppTab.templates);

      // Templates -> Notes
      expect(nav.handleBack(), isTrue);
      expect(nav.currentTab, AppTab.notes);

      // Ya en raíz de Notas -> permite salida
      expect(nav.handleBack(), isFalse);

      // Si arranca directamente en Ajustes sin historial, back va a Notas
      final navDirect = NavigationState(
        initialTab: AppTab.settings,
        persistLastTab: false,
      );
      expect(navDirect.handleBack(), isTrue);
      expect(navDirect.currentTab, AppTab.notes);
      expect(navDirect.handleBack(), isFalse);

      nav.dispose();
      navDirect.dispose();
    });
  });

  group('AppRouter deep links (#156)', () {
    test('parseDeepLink resuelve notas, libreta, paciente, plantillas, recuadros y DLC',
        () {
      final noteLink = AppRouter.parseDeepLink('/notes/n-42');
      expect(noteLink?.routeName, AppRoutes.noteDetail);
      expect((noteLink?.arguments as NoteDetailRouteArgs).noteId, 'n-42');

      final notebookLink = AppRouter.parseDeepLink('/notes/n-42/notebook');
      expect(notebookLink?.routeName, AppRoutes.notebook);
      expect((notebookLink?.arguments as NotebookRouteArgs).noteId, 'n-42');

      final patientLink = AppRouter.parseDeepLink('/patients/pat-9');
      expect(patientLink?.routeName, AppRoutes.patientTimeline);
      expect(
        (patientLink?.arguments as PatientTimelineRouteArgs).patientId,
        'pat-9',
      );

      final tplPreview = AppRouter.parseDeepLink('/templates/tpl-soap');
      expect(tplPreview?.routeName, AppRoutes.templatePreview);
      expect(
        (tplPreview?.arguments as TemplatePreviewRouteArgs).templateId,
        'tpl-soap',
      );

      final tplBoxes = AppRouter.parseDeepLink('/templates/tpl-soap/boxes');
      expect(tplBoxes?.routeName, AppRoutes.templateFormatClassifier);
      expect(
        (tplBoxes?.arguments as TemplateFormatClassifierRouteArgs).templateId,
        'tpl-soap',
      );

      final dlcLink = AppRouter.parseDeepLink('/settings/dlc');
      expect(dlcLink?.routeName, AppRoutes.aiProDlc);

      final tabLink = AppRouter.parseDeepLink('/tab/templates');
      expect(tabLink?.routeName, AppRoutes.shell);
      expect(tabLink?.tab, AppTab.templates);

      expect(AppRouter.parseDeepLink('/desconocida/xyz'), isNull);
    });
  });

  group('AppShell PopScope back handling (#156)', () {
    testWidgets('botón atrás desde Ajustes vuelve al tab anterior sin cerrar',
        (tester) async {
      final session = _testSession();
      final aiSettings = AiSettings();
      final navigation = NavigationState(persistLastTab: false);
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
      await tester.pump();

      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('Plantillas'),
        ),
      );
      await tester.pump();
      expect(navigation.currentTab, AppTab.templates);

      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('Ajustes'),
        ),
      );
      await tester.pump();
      expect(navigation.currentTab, AppTab.settings);

      // Simula botón Atrás del sistema
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(navigation.currentTab, AppTab.templates);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(navigation.currentTab, AppTab.notes);
    });
  });
}
