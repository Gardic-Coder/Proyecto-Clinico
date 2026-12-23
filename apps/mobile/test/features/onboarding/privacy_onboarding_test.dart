import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mednexo/ai/ai_settings.dart';
import 'package:mednexo/api/api_client.dart';
import 'package:mednexo/api/models.dart';
import 'package:mednexo/app/app.dart';
import 'package:mednexo/app/state/navigation_state.dart';
import 'package:mednexo/app/state/session.dart';
import 'package:mednexo/design_system/design_system.dart';
import 'package:mednexo/features/onboarding/privacy_onboarding_screen.dart';
import 'package:mednexo/platform/secure/keystore_secure_store.dart';
import 'package:mednexo/privacy/privacy_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('PrivacyOnboardingScreen y consentimientos separados (#36)', () {
    testWidgets(
        'recorre los 3 pasos en nativo, persiste consentimientos separados y exige confirmación',
        (tester) async {
      final store = InMemoryPrivacyPreferencesStore();
      final privacy = PrivacySettings(store: store);
      addTearDown(privacy.dispose);
      await privacy.load();

      expect(privacy.onboardingCompleted, isFalse);
      expect(privacy.serverAiTextConsent, isFalse);
      expect(privacy.serverAiMediaConsent, isFalse);

      var completed = false;
      await tester.pumpWidget(
        MaterialApp(
          home: PrivacyOnboardingScreen(
            isWeb: false,
            privacySettings: privacy,
            onCompleted: () => completed = true,
          ),
        ),
      );

      // Paso 1: Dónde viven los datos (local-first + ZK)
      expect(find.text('Privacidad y tus datos (1/3)'), findsOneWidget);
      expect(find.text('Base de datos local SQLCipher v4 (AES-256)'),
          findsOneWidget);
      expect(find.text('Nube Zero-Knowledge y sincronización'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('onboarding_next_button')));
      await tester.pumpAndSettle();

      // Paso 2: Light / Plus / Offline Plus + consentimientos separados (OFF por defecto)
      expect(find.text('Privacidad y tus datos (2/3)'), findsOneWidget);
      expect(find.text('Light — 100 % offline'), findsOneWidget);
      expect(find.text('Plus — IA de servidor con cuota (TEE + ZDR)'),
          findsOneWidget);
      expect(find.text('Offline Plus — DLC de pago único (solo nativo)'),
          findsOneWidget);

      final textSwitch =
          find.byKey(const ValueKey('onboarding_server_ai_text_switch'));
      await tester.dragUntilVisible(
        textSwitch,
        find.byType(ListView),
        const Offset(0, -250),
      );
      await tester.pumpAndSettle();
      await tester.tap(textSwitch);
      await tester.pump();
      // Dejamos media transitoria desactivada para probar separación

      await tester.tap(find.byKey(const ValueKey('onboarding_next_button')));
      await tester.pumpAndSettle();

      // Paso 3: Frase de 24 palabras y pérdida irreversible sin backup
      expect(find.text('Privacidad y tus datos (3/3)'), findsOneWidget);
      expect(
        find.text('Sin backup o frase de recuperación la pérdida es irreversible'),
        findsOneWidget,
      );
      expect(find.text('Frase de recuperación de 24 palabras'), findsOneWidget);

      final finishBtn = find.byKey(const ValueKey('onboarding_finish_button'));
      expect(tester.widget<FilledButton>(finishBtn).onPressed, isNull);

      final ackBox = find.byKey(const ValueKey('onboarding_ack_checkbox'));
      await tester.dragUntilVisible(
        ackBox,
        find.byType(ListView),
        const Offset(0, -250),
      );
      await tester.pumpAndSettle();
      await tester.tap(ackBox);
      await tester.pump();

      expect(tester.widget<FilledButton>(finishBtn).onPressed, isNotNull);
      await tester.tap(finishBtn);
      await tester.pumpAndSettle();

      expect(completed, isTrue);
      expect(privacy.onboardingCompleted, isTrue);
      expect(privacy.serverAiTextConsent, isTrue);
      expect(privacy.serverAiMediaConsent, isFalse);
      expect(privacy.recoveryPhraseAcknowledged, isTrue);

      // Persistencia al recargar en una nueva instancia
      final reloaded = PrivacySettings(store: store);
      addTearDown(reloaded.dispose);
      await reloaded.load();
      expect(reloaded.onboardingCompleted, isTrue);
      expect(reloaded.serverAiTextConsent, isTrue);
      expect(reloaded.serverAiMediaConsent, isFalse);
      expect(reloaded.recoveryPhraseAcknowledged, isTrue);
    });

    testWidgets('en modo PWA explica límites de Safari iOS y nube ZK obligatoria',
        (tester) async {
      final privacy = PrivacySettings(store: InMemoryPrivacyPreferencesStore());
      addTearDown(privacy.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: PrivacyOnboardingScreen(
            isWeb: true,
            privacySettings: privacy,
          ),
        ),
      );

      expect(
        find.text('Límites de la PWA en Safari iOS y navegadores'),
        findsOneWidget,
      );
      expect(
        find.text('Nube cifrada Zero-Knowledge obligatoria'),
        findsOneWidget,
      );
    });

    testWidgets(
        'RootGate muestra onboarding en primer uso cuando enableFirstRunOnboarding=true y permite revocar en Ajustes',
        (tester) async {
      final store = InMemoryPrivacyPreferencesStore();
      final privacy = PrivacySettings(store: store);
      await privacy.load();

      final session = Session(
        initialUser: const User(id: 'u1', email: 'medico@mednexo.local'),
        restoring: false,
        secureStore: InMemorySecureKeyValueStore(),
        client: ApiClient(
          httpClient: MockClient((_) async => http.Response('{}', 200)),
        ),
      );
      final aiSettings = AiSettings();
      final navigation = NavigationState()..selectTab(AppTab.settings);
      final themeController = ThemeController(
        store: InMemoryThemePreferencesStore(),
      );
      addTearDown(() {
        privacy.dispose();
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
          privacySettings: privacy,
          autoInitializeStorage: false,
          enableFirstRunOnboarding: true,
        ),
      );

      // Primer uso -> entra en el onboarding de 3 pasos
      expect(find.text('Privacidad y tus datos (1/3)'), findsOneWidget);

      // Completar onboarding con ambos consentimientos activados
      await privacy.completeOnboarding(
        serverAiTextConsent: true,
        serverAiMediaConsent: true,
        recoveryPhraseAcknowledged: true,
      );
      await tester.pumpAndSettle();

      // Ahora muestra AppShell (Ajustes) y permite revocar desde Privacidad y datos
      final privacyTile = find.text('Privacidad y datos');
      await tester.dragUntilVisible(
        privacyTile,
        find.byType(ListView),
        const Offset(0, -250),
      );
      await tester.pumpAndSettle();
      await tester.tap(privacyTile);
      await tester.pumpAndSettle();

      final textSwitch =
          find.byKey(const ValueKey('privacy_server_ai_text_switch'));
      await tester.dragUntilVisible(
        textSwitch,
        find.byType(ListView),
        const Offset(0, -250),
      );
      await tester.pumpAndSettle();
      await tester.tap(textSwitch);
      await tester.pump();
      expect(privacy.serverAiTextConsent, isFalse);
      expect(privacy.serverAiMediaConsent, isTrue);
    });
  });
}
