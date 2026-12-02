import 'package:flutter/material.dart';

import '../ai/ai_settings.dart';
import '../config.dart';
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
    this.enableAiCapture = AppConfig.enableAiCapture,
  });

  final Session? session;
  final AiSettings? aiSettings;
  final NavigationState? navigation;
  final bool enableAiCapture;

  @override
  State<MedNexoApp> createState() => _MedNexoAppState();
}

class _MedNexoAppState extends State<MedNexoApp> {
  late final Session _session;
  late final AiSettings _aiSettings;
  late final NavigationState _navigation;
  late final AppRouter _router;

  late final bool _ownsSession;
  late final bool _ownsAiSettings;
  late final bool _ownsNavigation;

  @override
  void initState() {
    super.initState();
    _ownsSession = widget.session == null;
    _ownsAiSettings = widget.aiSettings == null;
    _ownsNavigation = widget.navigation == null;

    _session = widget.session ?? (Session()..restore());
    _aiSettings = widget.aiSettings ?? (AiSettings()..load());
    _navigation = widget.navigation ?? NavigationState();
    _router = AppRouter(enableAiCapture: widget.enableAiCapture);
  }

  @override
  void dispose() {
    if (_ownsSession) _session.dispose();
    if (_ownsAiSettings) _aiSettings.dispose();
    if (_ownsNavigation) _navigation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      session: _session,
      aiSettings: _aiSettings,
      navigation: _navigation,
      child: MaterialApp(
        title: 'MedNexo',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFF0E7C86),
            brightness: Brightness.light,
          ),
          useMaterial3: true,
          inputDecorationTheme: const InputDecorationTheme(
            border: OutlineInputBorder(),
            isDense: true,
          ),
        ),
        initialRoute: AppRoutes.root,
        onGenerateRoute: _router.onGenerateRoute,
      ),
    );
  }
}
