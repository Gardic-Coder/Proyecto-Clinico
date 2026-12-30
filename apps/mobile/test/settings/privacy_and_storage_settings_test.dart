import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import 'package:mednexo/features/settings/storage_settings_screen.dart';
import 'package:mednexo/privacy/privacy_settings.dart';
import 'package:mednexo/storage/local_storage_controller.dart';
import 'package:mednexo/platform/secure/keystore_secure_store.dart';
import 'package:mednexo/storage/storage_usage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SpyWipeStorageController extends LocalStorageController {
  _SpyWipeStorageController({
    required Directory supportDir,
  }) : super(
          directoryProvider: () async => supportDir,
          secureStore: InMemorySecureKeyValueStore(),
        );

  bool wipeCalled = false;
  bool? wipeReinitializeArg;

  @override
  Future<void> wipeAllLocalData({bool reinitialize = false}) async {
    wipeCalled = true;
    wipeReinitializeArg = reinitialize;
  }
}

class _FakeStorageUsageService extends StorageUsageService {
  _FakeStorageUsageService({
    required this.snapshot,
  });

  StorageUsageSnapshot snapshot;
  int clearCalls = 0;

  @override
  Future<StorageUsageSnapshot> inspect() async => snapshot;

  @override
  Future<int> clearTemporaryCache() async {
    clearCalls++;
    snapshot = StorageUsageSnapshot(
      databaseBytes: snapshot.databaseBytes,
      cacheBytes: 0,
      modelsBytes: snapshot.modelsBytes,
      activeNotesCount: snapshot.activeNotesCount,
      customTemplatesCount: snapshot.customTemplatesCount,
      customCalculatorsCount: snapshot.customCalculatorsCount,
      isDatabaseEncrypted: snapshot.isDatabaseEncrypted,
      hasDatabaseFile: snapshot.hasDatabaseFile,
      measuredAt: DateTime.now(),
    );
    return 2048;
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('PrivacySettings', () {
    test('inicia con analytics beta activo y crash reports desactivado (true/false)', () {
      final settings = PrivacySettings(
        store: InMemoryPrivacyPreferencesStore(),
      );
      addTearDown(settings.dispose);

      expect(settings.analyticsOptIn, isTrue);
      expect(settings.crashReportsOptIn, isFalse);
      expect(settings.isLoaded, isFalse);
    });

    test('persiste y recarga interruptores en almacén y SharedPreferences',
        () async {
      final store = InMemoryPrivacyPreferencesStore();
      final first = PrivacySettings(store: store);
      addTearDown(first.dispose);

      await first.setAnalyticsOptIn(true);
      await first.setCrashReportsOptIn(true);

      final second = PrivacySettings(store: store);
      addTearDown(second.dispose);
      await second.load();

      expect(second.isLoaded, isTrue);
      expect(second.analyticsOptIn, isTrue);
      expect(second.crashReportsOptIn, isTrue);

      await second.reset();
      expect(second.analyticsOptIn, isFalse);
      expect(second.crashReportsOptIn, isFalse);

      final prefsFirst = PrivacySettings();
      addTearDown(prefsFirst.dispose);
      await prefsFirst.setAnalyticsOptIn(true);

      final prefsSecond = PrivacySettings();
      addTearDown(prefsSecond.dispose);
      await prefsSecond.load();
      expect(prefsSecond.analyticsOptIn, isTrue);
      expect(prefsSecond.crashReportsOptIn, isFalse);
    });
  });

  group('StorageUsageService', () {
    test('formatStorageBytes formatea unidades legibles', () {
      expect(formatStorageBytes(0), '0 B');
      expect(formatStorageBytes(512), '512 B');
      expect(formatStorageBytes(1536), '1.50 KB');
      expect(formatStorageBytes(15 * 1024 * 1024), '15.0 MB');
    });

    test('mide archivos reales y limpia caché sin tocar la BD cifrada',
        () async {
      final root =
          await Directory.systemTemp.createTemp('mednexo_storage_usage_');
      addTearDown(() async {
        if (await root.exists()) {
          await root.delete(recursive: true);
        }
      });

      final supportDir = Directory('${root.path}/support')..createSync();
      final cacheDir = Directory('${root.path}/cache')..createSync();
      final docsDir = Directory('${root.path}/docs')..createSync();

      final dbFile = File('${supportDir.path}/mednexo_clinical.db')
        ..writeAsBytesSync(List<int>.filled(4096, 7));
      final cacheFile = File('${cacheDir.path}/capture_tmp.jpg')
        ..writeAsBytesSync(List<int>.filled(2048, 3));
      final modelsDir = Directory('${docsDir.path}/models/whisper_base')
        ..createSync(recursive: true);
      File('${modelsDir.path}/model.onnx')
          .writeAsBytesSync(List<int>.filled(1024, 9));

      final service = StorageUsageService(
        supportDirectoryProvider: () async => supportDir,
        cacheDirectoryProvider: () async => cacheDir,
        documentsDirectoryProvider: () async => docsDir,
      );

      final before = await service.inspect();
      expect(before.hasDatabaseFile, isTrue);
      expect(before.isDatabaseEncrypted, isTrue);
      expect(before.databaseBytes, 4096);
      expect(before.cacheBytes, 2048);
      expect(before.modelsBytes, 1024);
      expect(before.totalBytes, 7168);

      final freed = await service.clearTemporaryCache();
      expect(freed, 2048);
      expect(await cacheFile.exists(), isFalse);
      expect(await dbFile.exists(), isTrue);

      final after = await service.inspect();
      expect(after.cacheBytes, 0);
      expect(after.databaseBytes, 4096);
      expect(after.modelsBytes, 1024);
    });
  });

  group('Pantallas de Privacidad y Almacenamiento en Ajustes', () {
    testWidgets(
        'Ajustes -> Privacidad y datos muestra transparencia local-first, opt-in y copia /privacy',
        (tester) async {
      String? copiedText;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copiedText = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      final privacyStore = InMemoryPrivacyPreferencesStore();
      final privacySettings = PrivacySettings(
        store: privacyStore,
        initialAnalyticsOptIn: false,
        initialOnboardingCompleted: true,
      );
      final session = Session(
        initialUser: const User(id: 'u1', email: 'medico@mednexo.local'),
        restoring: false,
        secureStore: InMemorySecureKeyValueStore(),
        client: ApiClient(
          baseUrl: 'https://mednexo-api.gardic-coder.dev',
          httpClient: MockClient((_) async => http.Response('{}', 200)),
        ),
      );
      final aiSettings = AiSettings();
      final navigation = NavigationState()..selectTab(AppTab.settings);
      final themeController = ThemeController(
        store: InMemoryThemePreferencesStore(),
      );
      addTearDown(() {
        privacySettings.dispose();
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
          privacySettings: privacySettings,
          autoInitializeStorage: false,
        ),
      );

      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(find.text('Privacidad y datos'), 200);
      await tester.tap(find.text('Privacidad y datos'));
      await tester.pumpAndSettle();

      expect(find.text('Modelo local-first estricto'), findsOneWidget);
      expect(find.text('Base de datos clínica cifrada'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Solo cuenta y sesión (HTTPS/TLS)'),
        200,
      );
      expect(find.text('Solo cuenta y sesión (HTTPS/TLS)'), findsOneWidget);
      expect(privacySettings.analyticsOptIn, isFalse);
      expect(privacySettings.crashReportsOptIn, isFalse);

      await tester.scrollUntilVisible(
        find.text('Métricas anónimas de uso'),
        200,
      );
      await tester.tap(find.text('Métricas anónimas de uso'));
      await tester.pump();
      expect(privacySettings.analyticsOptIn, isTrue);
      expect(
        await privacyStore.readBool(PrivacySettings.analyticsOptInKey),
        isTrue,
      );

      await tester.scrollUntilVisible(
        find.text('Copiar enlace'),
        200,
      );
      await tester.tap(find.text('Copiar enlace'));
      await tester.pumpAndSettle();
      expect(copiedText, 'https://mednexo-api.gardic-coder.dev/privacy');
    });

    testWidgets(
        'Ajustes -> Almacenamiento local limpia caché y exige escribir BORRAR para wipe',
        (tester) async {
      final tempDir =
          Directory.systemTemp.createTempSync('mednexo_storage_ui_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final spyStorage = _SpyWipeStorageController(supportDir: tempDir);
      final fakeUsage = _FakeStorageUsageService(
        snapshot: StorageUsageSnapshot(
          databaseBytes: 12288,
          cacheBytes: 2048,
          modelsBytes: 0,
          activeNotesCount: 7,
          customTemplatesCount: 2,
          customCalculatorsCount: 1,
          isDatabaseEncrypted: true,
          hasDatabaseFile: true,
          measuredAt: DateTime.now(),
        ),
      );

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
      final privacySettings = PrivacySettings(
        store: InMemoryPrivacyPreferencesStore(),
        initialOnboardingCompleted: true,
      );
      addTearDown(() {
        spyStorage.dispose();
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
          storage: spyStorage,
          autoInitializeStorage: false,
        ),
      );
      await tester.pumpAndSettle();

      // Verifica que Ajustes muestra el acceso a Almacenamiento local.
      await tester.scrollUntilVisible(find.text('Almacenamiento local'), 200);
      expect(find.text('Almacenamiento local'), findsOneWidget);

      // Montar StorageSettingsScreen con el servicio simulado para verificar
      // métricas exactas, limpieza de caché y confirmación BORRAR.
      await tester.pumpWidget(
        AppScope(
          session: session,
          aiSettings: aiSettings,
          navigation: navigation,
          theme: themeController,
          privacy: privacySettings,
          storage: spyStorage,
          child: MaterialApp(
            theme: themeController.lightTheme,
            home: _DirectStorageScreen(usageService: fakeUsage),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('SQLCipher v4'), findsOneWidget);
      expect(find.text('7'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Limpiar caché temporal'),
        200,
      );
      await tester.tap(find.text('Limpiar caché temporal'));
      await tester.pumpAndSettle();
      expect(fakeUsage.clearCalls, 1);

      await tester.scrollUntilVisible(
        find.text('Borrar todos los datos locales'),
        200,
      );
      await tester.tap(find.text('Borrar todos los datos locales'));
      await tester.pumpAndSettle();
      expect(find.text('¿Borrar todos los datos locales?'), findsOneWidget);

      // Sin escribir BORRAR, el botón destructivo permanece deshabilitado.
      final disabledButton = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Eliminar datos locales'),
      );
      expect(disabledButton.onPressed, isNull);

      await tester.enterText(
        find.widgetWithText(TextField, 'Escribe BORRAR para confirmar'),
        'BORRAR',
      );
      await tester.pump();

      await tester.tap(
        find.widgetWithText(FilledButton, 'Eliminar datos locales'),
      );
      await tester.pumpAndSettle();

      expect(spyStorage.wipeCalled, isTrue);
      expect(spyStorage.wipeReinitializeArg, isTrue);
    });
  });
}

class _DirectStorageScreen extends StatelessWidget {
  const _DirectStorageScreen({required this.usageService});

  final StorageUsageService usageService;

  @override
  Widget build(BuildContext context) {
    // Reutiliza la pantalla real con el servicio inyectado.
    return StorageSettingsScreen(usageService: usageService);
  }
}
