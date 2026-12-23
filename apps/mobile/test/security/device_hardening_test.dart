import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/app/state/app_scope.dart';
import 'package:mednexo/platform/storage/clinical_storage.dart';
import 'package:mednexo/security/device_hardening.dart';
import 'package:mednexo/storage/dek_manager.dart';
import 'package:mednexo/storage/local_storage_controller.dart';
import 'package:mednexo/storage/temp_file_cleaner.dart';
import 'package:mednexo/templates/models/note_models.dart';
import 'package:mednexo/templates/registry/asset_template_source.dart';
import 'package:mednexo/calculators/models/calculator_definition.dart';
import 'package:mednexo/calculators/registry/asset_calculator_source.dart';
import 'package:mednexo/platform/secure/keystore_secure_store.dart';
import 'package:mednexo/widgets/device_hardening_guard.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DeviceHardeningController (SEC-17 / #138)', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('FLAG_SECURE se activa al entrar a pantallas clínicas y se libera al salir',
        () async {
      final bridge = _FakeDeviceSecurityBridge();
      final controller = DeviceHardeningController(bridge: bridge);

      expect(controller.isFlagSecureActive, isFalse);
      await controller.acquireScreenProtection();
      expect(controller.isFlagSecureActive, isTrue);
      expect(bridge.flagSecureHistory, [true]);

      // Segundo nivel anidado mantiene FLAG_SECURE
      await controller.acquireScreenProtection();
      expect(controller.protectedScreenDepth, 2);
      await controller.releaseScreenProtection();
      expect(controller.isFlagSecureActive, isTrue);

      await controller.releaseScreenProtection();
      expect(controller.protectedScreenDepth, 0);
      expect(controller.isFlagSecureActive, isFalse);
      expect(bridge.flagSecureHistory, [true, false]);
    });

    test('bloqueo por inactividad y cortina de privacidad en segundo plano',
        () async {
      var now = DateTime(2026, 12, 23, 10, 0);
      final controller = DeviceHardeningController(
        bridge: _FakeDeviceSecurityBridge(),
        clock: () => now,
        initialInactivityLockEnabled: true,
        initialInactivityTimeout: const Duration(minutes: 5),
      );

      expect(controller.isLocked, isFalse);
      expect(controller.checkInactivity(), isFalse);

      // Pasa a segundo plano -> activa cortina de privacidad
      controller.handleLifecycleState(AppLifecycleState.paused);
      expect(controller.isPrivacyCurtainVisible, isTrue);

      // Vuelve tras 6 minutos -> bloquea la sesión y oculta cortina
      now = now.add(const Duration(minutes: 6));
      controller.handleLifecycleState(AppLifecycleState.resumed);
      expect(controller.isPrivacyCurtainVisible, isFalse);
      expect(controller.isLocked, isTrue);

      // Desbloqueo reinicia el temporizador
      controller.unlock();
      expect(controller.isLocked, isFalse);
      expect(controller.checkInactivity(), isFalse);

      // Tras 5 minutos sin actividad -> bloquea
      now = now.add(const Duration(minutes: 5));
      expect(controller.checkInactivity(), isTrue);
      expect(controller.isLocked, isTrue);
    });

    test('dispositivo rooteado/comprometido aplica degradación segura y fuerza FLAG_SECURE',
        () async {
      final bridge = _FakeDeviceSecurityBridge(
        integrity: const DeviceIntegrityStatus(
          platform: 'android',
          compromised: true,
          reasons: ['su_binary_present', 'test_keys_build'],
          supportsFlagSecure: true,
          supportsDeviceCredential: true,
        ),
      );
      final controller = DeviceHardeningController(
        bridge: bridge,
        initialScreenProtection: false,
        initialPrivacyCurtainEnabled: false,
      );

      await controller.evaluateDeviceIntegrity();

      expect(controller.isDeviceCompromised, isTrue);
      expect(controller.screenProtectionEnabled, isTrue);
      expect(controller.privacyCurtainEnabled, isTrue);
      expect(controller.isFlagSecureActive, isTrue);

      // No se permite apagar protección en dispositivo comprometido
      await controller.setScreenProtectionEnabled(false);
      expect(controller.screenProtectionEnabled, isTrue);
    });

    test('WebDeviceSecurityBridge reporta ausencia de FLAG_SECURE en PWA',
        () async {
      const bridge = WebDeviceSecurityBridge();
      final integrity = await bridge.checkIntegrity();
      expect(integrity.platform, 'web');
      expect(integrity.supportsFlagSecure, isFalse);
      expect(await bridge.setFlagSecure(true), isFalse);
    });

    test(
        'wipeAllLocalData elimina BD, slot de autoguardado, WAV/imágenes temporales y DEK',
        () async {
      final root = await Directory.systemTemp.createTemp('mednexo_sec17_');
      addTearDown(() async {
        if (await root.exists()) await root.delete(recursive: true);
      });
      final supportDir = await Directory(p.join(root.path, 'support')).create();
      final docsDir = await Directory(p.join(root.path, 'docs')).create();
      final cacheDir = await Directory(p.join(root.path, 'cache')).create();
      final secureStore = InMemorySecureKeyValueStore();

      final controller = LocalStorageController(
        directoryProvider: () async => supportDir,
        documentsDirectoryProvider: () async => docsDir,
        cacheDirectoryProvider: () async => cacheDir,
        tempFileCleaner: NativeTempFileCleaner(
          cacheDirectoryProvider: () async => cacheDir,
          systemTempDirectoryProvider: () async => cacheDir,
          documentsDirectoryProvider: () async => docsDir,
        ),
        secureStore: secureStore,
        officialTemplateSource: AssetTemplateSource(),
        officialCalculatorSource: _EmptyCalculatorSource(),
      );
      addTearDown(controller.dispose);

      await controller.initialize();
      expect(controller.isReady, isTrue, reason: controller.errorMessage);
      final tpl = controller.templateRegistry!.all().first;

      // Guardar borrador en slot de autoguardado y temporales de captura
      await controller.noteDraftStore!.saveDraft(
        NoteAutosaveDraft(
          templateId: tpl.id,
          templateVersion: tpl.currentVersion,
          title: 'Nota en edición',
          status: NoteStatus.draft,
          values: const [],
          updatedAt: DateTime.now(),
        ),
      );
      expect(await controller.noteDraftStore!.hasDraft(), isTrue);

      final wav = File(p.join(cacheDir.path, 'mednexo-rec-1.wav'));
      final img = File(p.join(cacheDir.path, 'mednexo-filtered-1.jpg'));
      await wav.writeAsBytes([1, 2, 3]);
      await img.writeAsBytes([4, 5, 6]);

      await controller.wipeAllLocalData(reinitialize: false);

      expect(await supportDir.list().toList(), isEmpty);
      expect(await cacheDir.list().toList(), isEmpty);
      expect(await secureStore.read(DekManager.defaultStorageKey), isNull);
    });
  });

  testWidgets('ClinicalScreenSecureGuard activa FLAG_SECURE y DeviceHardeningOverlay bloquea UI',
      (tester) async {
    final bridge = _FakeDeviceSecurityBridge();
    final controller = DeviceHardeningController(bridge: bridge);

    await tester.pumpWidget(
      MaterialApp(
        home: DeviceHardeningScope(
          controller: controller,
          child: DeviceHardeningOverlay(
            controller: controller,
            child: const ClinicalScreenSecureGuard(
              child: Scaffold(body: Text('Nota clínica')),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(controller.isFlagSecureActive, isTrue);
    expect(find.text('Nota clínica'), findsOneWidget);

    controller.lockNow();
    await tester.pump();
    expect(find.byKey(const ValueKey('device_inactivity_lock_view')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('device_unlock_button')));
    await tester.pump();
    expect(controller.isLocked, isFalse);
  });
}

class _FakeDeviceSecurityBridge implements DeviceSecurityBridge {
  _FakeDeviceSecurityBridge({
    this.integrity = DeviceIntegrityStatus.unknownNative,
  });

  final DeviceIntegrityStatus integrity;
  final List<bool> flagSecureHistory = <bool>[];

  @override
  Future<DeviceIntegrityStatus> checkIntegrity() async => integrity;

  @override
  Future<bool> setFlagSecure(bool enabled) async {
    flagSecureHistory.add(enabled);
    return true;
  }
}

class _EmptyCalculatorSource implements OfficialCalculatorSource {
  @override
  Future<List<CalculatorDefinition>> loadOfficialCalculators() async =>
      const <CalculatorDefinition>[];
}
