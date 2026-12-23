import 'dart:async';

import 'package:flutter/material.dart';

import '../ai/ai_settings.dart';
import '../ai/dlc/dlc_manager.dart';
import '../ai/rag/offline_rag_engine.dart';
import '../config.dart';
import '../design_system/theme/theme_controller.dart';
import '../features/updates/app_update_controller.dart';
import '../patients/state/active_patient_controller.dart';
import '../platform/platforms.dart';
import '../privacy/privacy_settings.dart';
import '../security/device_hardening.dart';
import '../widgets/device_hardening_guard.dart';
import 'router/app_router.dart';
import 'router/app_routes.dart';
import 'state/app_scope.dart';
import 'state/navigation_state.dart';
import 'state/session.dart';

class MedNexoApp extends StatefulWidget {
  const MedNexoApp({
    super.key,
    this.backend,
    this.session,
    this.aiSettings,
    this.navigation,
    this.themeController,
    this.privacySettings,
    this.storage,
    this.storageUsage,
    this.tempFileCleaner,
    this.deviceHardening,
    this.activePatient,
    this.dlcManager,
    this.ragEngine,
    this.appUpdateController,
    this.autoInitializeStorage = true,
    this.enableAiCapture = AppConfig.enableAiCapture,
    this.enableFirstRunOnboarding = false,
  });

  /// Backend de plataforma resuelto por el bootstrap (nativo o web).
  final PlatformBackend? backend;
  final Session? session;
  final AiSettings? aiSettings;
  final NavigationState? navigation;
  final ThemeController? themeController;
  final PrivacySettings? privacySettings;
  final ClinicalStorage? storage;
  final StorageUsage? storageUsage;
  final TempFileCleaner? tempFileCleaner;
  final DeviceHardeningController? deviceHardening;
  final ActivePatientController? activePatient;
  final DlcManager? dlcManager;
  final OfflineRagEngine? ragEngine;
  final AppUpdateController? appUpdateController;
  final bool autoInitializeStorage;
  final bool enableAiCapture;
  final bool enableFirstRunOnboarding;

  @override
  State<MedNexoApp> createState() => _MedNexoAppState();
}

class _MedNexoAppState extends State<MedNexoApp> {
  late final Session _session;
  late final AiSettings _aiSettings;
  late final NavigationState _navigation;
  late final ThemeController _themeController;
  late final PrivacySettings _privacySettings;
  late final ClinicalStorage? _storage;
  late final StorageUsage? _storageUsage;
  late final TempFileCleaner _tempFileCleaner;
  late final DeviceHardeningController _deviceHardening;
  late final ActivePatientController _activePatient;
  late final DlcManager _dlcManager;
  late final OfflineRagEngine _ragEngine;
  late final AppUpdateController _appUpdateController;
  late final AppRouter _router;

  late final bool _ownsSession;
  late final bool _ownsAiSettings;
  late final bool _ownsNavigation;
  late final bool _ownsThemeController;
  late final bool _ownsPrivacySettings;
  late final bool _ownsStorage;
  late final bool _ownsDeviceHardening;
  late final bool _ownsActivePatient;
  late final bool _ownsDlcManager;
  late final bool _ownsRagEngine;
  late final bool _ownsAppUpdateController;

  @override
  void initState() {
    super.initState();
    _ownsSession = widget.session == null;
    _ownsAiSettings = widget.aiSettings == null;
    _ownsNavigation = widget.navigation == null;
    _ownsThemeController = widget.themeController == null;
    _ownsPrivacySettings = widget.privacySettings == null;
    _ownsStorage = widget.storage == null && widget.autoInitializeStorage;
    _ownsDeviceHardening = widget.deviceHardening == null;
    _ownsActivePatient = widget.activePatient == null;
    _ownsDlcManager = widget.dlcManager == null;
    _ownsRagEngine = widget.ragEngine == null;
    _ownsAppUpdateController = widget.appUpdateController == null;
    _activePatient = widget.activePatient ?? ActivePatientController();

    _tempFileCleaner = widget.tempFileCleaner ??
        widget.backend?.tempFileCleaner ??
        createTempFileCleaner();
    _deviceHardening =
        widget.deviceHardening ?? (DeviceHardeningController()..initialize());

    _session = widget.session ??
        (Session(
          secureStore: widget.backend?.secretKeyValueStore,
          onLogoutCleanup: () async {
            await _tempFileCleaner.cleanOnLogout();
          },
        )..restore());
    if (widget.session != null && _session.onLogoutCleanup == null) {
      _session.onLogoutCleanup = () async {
        await _tempFileCleaner.cleanOnLogout();
      };
    }
    unawaited(_tempFileCleaner.cleanOnStartup());
    _aiSettings = widget.aiSettings ?? (AiSettings()..load());
    _navigation = widget.navigation ?? (NavigationState()..load());
    _themeController = widget.themeController ?? (ThemeController()..load());
    _privacySettings = widget.privacySettings ?? (PrivacySettings()..load());
    _dlcManager =
        widget.dlcManager ?? (DlcManager(api: _session.api)..initialize());
    _ragEngine = widget.ragEngine ?? OfflineRagEngine(dlcManager: _dlcManager);
    _appUpdateController = widget.appUpdateController ?? AppUpdateController();
    if (_appUpdateController.isSupported) {
      unawaited(_appUpdateController.loadInstalledVersion());
      unawaited(_appUpdateController.checkForUpdate(silent: true));
    }

    final provided = widget.storage;
    if (provided != null) {
      _storage = provided;
    } else if (widget.backend != null) {
      _storage = widget.backend!.clinicalStorage;
      if (widget.autoInitializeStorage) {
        _storage!.initialize();
      }
    } else {
      _storage = widget.autoInitializeStorage
          ? (createClinicalStorage()..initialize())
          : null;
    }
    _storageUsage = widget.storageUsage ?? widget.backend?.storageUsage;

    _router = AppRouter(
      enableAiCapture: widget.enableAiCapture,
      enableFirstRunOnboarding: widget.enableFirstRunOnboarding,
    );
  }

  @override
  void dispose() {
    if (_ownsSession) _session.dispose();
    if (_ownsAiSettings) _aiSettings.dispose();
    if (_ownsNavigation) _navigation.dispose();
    if (_ownsThemeController) _themeController.dispose();
    if (_ownsPrivacySettings) _privacySettings.dispose();
    if (_ownsStorage) _storage?.dispose();
    if (_ownsDeviceHardening) _deviceHardening.dispose();
    if (_ownsActivePatient) _activePatient.dispose();
    if (_ownsRagEngine) unawaited(_ragEngine.unload());
    if (_ownsDlcManager) _dlcManager.dispose();
    if (_ownsAppUpdateController) _appUpdateController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      session: _session,
      aiSettings: _aiSettings,
      navigation: _navigation,
      theme: _themeController,
      privacy: _privacySettings,
      storage: _storage,
      storageUsage: _storageUsage,
      tempFileCleaner: _tempFileCleaner,
      deviceHardening: _deviceHardening,
      activePatient: _activePatient,
      dlcManager: _dlcManager,
      ragEngine: _ragEngine,
      appUpdate: _appUpdateController,
      child: ListenableBuilder(
        listenable: _themeController,
        builder: (context, _) {
          return MaterialApp(
            title: 'MedNexo',
            debugShowCheckedModeBanner: false,
            theme: _themeController.lightTheme,
            darkTheme: _themeController.darkTheme,
            themeMode: _themeController.themeMode,
            initialRoute: AppRoutes.root,
            onGenerateRoute: _router.onGenerateRoute,
            builder: (context, child) => DeviceHardeningOverlay(
              controller: _deviceHardening,
              child: child ?? const SizedBox.shrink(),
            ),
          );
        },
      ),
    );
  }
}
