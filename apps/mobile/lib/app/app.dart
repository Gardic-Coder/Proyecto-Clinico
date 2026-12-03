import 'package:flutter/material.dart';

import '../ai/ai_settings.dart';
import '../config.dart';
import '../design_system/theme/theme_controller.dart';
import '../privacy/privacy_settings.dart';
import '../storage/local_storage_controller.dart';
import 'router/app_router.dart';
import 'router/app_routes.dart';
import 'state/app_scope.dart';
import 'state/navigation_state.dart';
import 'state/session.dart';

class MedNexoApp extends StatefulWidget {
  const MedNexoApp({
    super.key,
    this.session,
    this.aiSettings,
    this.navigation,
    this.themeController,
    this.privacySettings,
    this.storage,
    this.autoInitializeStorage = true,
    this.enableAiCapture = AppConfig.enableAiCapture,
  });

  final Session? session;
  final AiSettings? aiSettings;
  final NavigationState? navigation;
  final ThemeController? themeController;
  final PrivacySettings? privacySettings;
  final LocalStorageController? storage;
  final bool autoInitializeStorage;
  final bool enableAiCapture;

  @override
  State<MedNexoApp> createState() => _MedNexoAppState();
}

class _MedNexoAppState extends State<MedNexoApp> {
  late final Session _session;
  late final AiSettings _aiSettings;
  late final NavigationState _navigation;
  late final ThemeController _themeController;
  late final PrivacySettings _privacySettings;
  late final LocalStorageController? _storage;
  late final AppRouter _router;

  late final bool _ownsSession;
  late final bool _ownsAiSettings;
  late final bool _ownsNavigation;
  late final bool _ownsThemeController;
  late final bool _ownsPrivacySettings;
  late final bool _ownsStorage;

  @override
  void initState() {
    super.initState();
    _ownsSession = widget.session == null;
    _ownsAiSettings = widget.aiSettings == null;
    _ownsNavigation = widget.navigation == null;
    _ownsThemeController = widget.themeController == null;
    _ownsPrivacySettings = widget.privacySettings == null;
    _ownsStorage = widget.storage == null && widget.autoInitializeStorage;

    _session = widget.session ?? (Session()..restore());
    _aiSettings = widget.aiSettings ?? (AiSettings()..load());
    _navigation = widget.navigation ?? NavigationState();
    _themeController = widget.themeController ?? (ThemeController()..load());
    _privacySettings = widget.privacySettings ?? (PrivacySettings()..load());
    _storage = widget.storage ??
        (widget.autoInitializeStorage
            ? (LocalStorageController()..initialize())
            : null);
    _router = AppRouter(enableAiCapture: widget.enableAiCapture);
  }

  @override
  void dispose() {
    if (_ownsSession) _session.dispose();
    if (_ownsAiSettings) _aiSettings.dispose();
    if (_ownsNavigation) _navigation.dispose();
    if (_ownsThemeController) _themeController.dispose();
    if (_ownsPrivacySettings) _privacySettings.dispose();
    if (_ownsStorage) _storage?.dispose();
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
          );
        },
      ),
    );
  }
}
