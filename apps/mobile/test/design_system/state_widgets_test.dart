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
import 'package:mednexo/platform/secure/keystore_secure_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _themed(Widget child, {Brightness brightness = Brightness.light}) {
  return MaterialApp(
    theme: AppTheme.build(
      palette: MedNexoPalette.clinicalTeal,
      brightness: brightness,
    ),
    home: Scaffold(body: child),
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('AppEmptyState muestra contenido y dispara acciones',
      (tester) async {
    var primaryTapped = false;
    var secondaryTapped = false;

    await tester.pumpWidget(
      _themed(
        AppEmptyState(
          icon: Icons.description_outlined,
          badgeText: 'Local',
          title: 'Sin notas todavía',
          description: 'Crea tu primera nota clínica cifrada.',
          actionLabel: 'Nueva nota',
          onAction: () => primaryTapped = true,
          secondaryActionLabel: 'Ver plantillas',
          onSecondaryAction: () => secondaryTapped = true,
        ),
      ),
    );

    expect(find.text('Local'), findsOneWidget);
    expect(find.text('Sin notas todavía'), findsOneWidget);
    expect(find.text('Crea tu primera nota clínica cifrada.'), findsOneWidget);

    await tester.tap(find.text('Nueva nota'));
    await tester.tap(find.text('Ver plantillas'));
    expect(primaryTapped, isTrue);
    expect(secondaryTapped, isTrue);
  });

  testWidgets('AppLoadingState soporta modo indicador y modo skeleton',
      (tester) async {
    await tester.pumpWidget(
      _themed(
        const AppLoadingState(
          message: 'Cargando notas',
          subtitle: 'Descifrando base local',
        ),
      ),
    );

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Cargando notas'), findsOneWidget);
    expect(find.text('Descifrando base local'), findsOneWidget);

    await tester.pumpWidget(
      _themed(
        const MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: AppLoadingState(useSkeleton: true, skeletonItemCount: 3),
        ),
      ),
    );

    expect(find.byType(AppSkeletonList), findsOneWidget);
    expect(find.byType(AppSkeletonBox), findsNWidgets(9));
  });

  testWidgets('AppErrorState muestra error y ejecuta reintento',
      (tester) async {
    var retried = false;
    var secondary = false;

    await tester.pumpWidget(
      _themed(
        AppErrorState(
          title: 'No se pudo cargar',
          message: 'Ocurrió un error al leer los datos locales.',
          detail: 'Código interno: E_READ',
          onRetry: () => retried = true,
          secondaryLabel: 'Volver',
          onSecondary: () => secondary = true,
        ),
      ),
    );

    expect(find.text('No se pudo cargar'), findsOneWidget);
    expect(find.text('Código interno: E_READ'), findsOneWidget);

    await tester.tap(find.text('Reintentar'));
    await tester.tap(find.text('Volver'));
    expect(retried, isTrue);
    expect(secondary, isTrue);
  });

  testWidgets('AppInlineBanner renderiza las 4 variantes semánticas',
      (tester) async {
    await tester.pumpWidget(
      _themed(
        const Column(
          children: [
            AppInlineBanner(message: 'Error crítico', tone: AppBannerTone.error),
            AppInlineBanner(message: 'Aviso', tone: AppBannerTone.warning),
            AppInlineBanner(message: 'Guardado', tone: AppBannerTone.success),
            AppInlineBanner(
              title: 'Información',
              message: 'Solo en dispositivo',
              tone: AppBannerTone.info,
            ),
          ],
        ),
        brightness: Brightness.dark,
      ),
    );

    expect(find.text('Error crítico'), findsOneWidget);
    expect(find.text('Aviso'), findsOneWidget);
    expect(find.text('Guardado'), findsOneWidget);
    expect(find.text('Información'), findsOneWidget);
    expect(find.text('Solo en dispositivo'), findsOneWidget);
  });

  testWidgets(
      'Ajustes permite cambiar tema y paleta sin mostrar nombres de paletas',
      (tester) async {
    final store = InMemoryThemePreferencesStore();
    final themeController = ThemeController(store: store);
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

    addTearDown(() {
      themeController.dispose();
      session.dispose();
      aiSettings.dispose();
      navigation.dispose();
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

    expect(find.text('Apariencia'), findsOneWidget);
    expect(find.text('Sistema'), findsOneWidget);
    expect(find.text('Claro'), findsOneWidget);
    expect(find.text('Oscuro'), findsOneWidget);

    // Ningún nombre interno de paleta se muestra como texto visible en la UI.
    for (final palette in MedNexoPalette.values) {
      expect(find.text(palette.internalName), findsNothing);
    }

    // Cambiar a modo oscuro y paleta Azul Hospitalario (solo por muestra visual).
    await tester.tap(find.text('Oscuro'));
    await tester.pump();
    expect(themeController.themeMode, ThemeMode.dark);

    await tester.tap(find.byKey(const ValueKey('palette_swatch_hospital_blue')));
    await tester.pump();
    expect(themeController.palette, MedNexoPalette.hospitalBlue);

    final materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(materialApp.themeMode, ThemeMode.dark);
    expect(
      materialApp.theme?.colorScheme.primary,
      MedNexoPalette.hospitalBlue.lightPrimary,
    );
    expect(
      materialApp.darkTheme?.colorScheme.primary,
      MedNexoPalette.hospitalBlue.darkPrimary,
    );
    expect(await store.read(ThemeController.themeModeKey), 'dark');
    expect(await store.read(ThemeController.paletteKey), 'hospital_blue');
  });
}
