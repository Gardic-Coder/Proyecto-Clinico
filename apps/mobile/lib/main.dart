import 'package:flutter/material.dart';

import 'ai/ai_settings.dart';
import 'screens/home_screen.dart';
import 'screens/login_screen.dart';
import 'session.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MedNexoApp());
}

class MedNexoApp extends StatefulWidget {
  const MedNexoApp({super.key});

  @override
  State<MedNexoApp> createState() => _MedNexoAppState();
}

class _MedNexoAppState extends State<MedNexoApp> {
  late final Session _session;
  late final AiSettings _aiSettings;

  @override
  void initState() {
    super.initState();
    _session = Session()..restore();
    _aiSettings = AiSettings()..load();
  }

  @override
  void dispose() {
    _session.dispose();
    _aiSettings.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SessionScope(
      session: _session,
      child: AiSettingsScope(
        settings: _aiSettings,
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
          home: const _Root(),
        ),
      ),
    );
  }
}

class SessionScope extends InheritedNotifier<Session> {
  const SessionScope({
    super.key,
    required Session session,
    required super.child,
  }) : super(notifier: session);

  static Session of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<SessionScope>();
    assert(scope != null, 'SessionScope no encontrado');
    return scope!.notifier!;
  }
}

class AiSettingsScope extends InheritedNotifier<AiSettings> {
  const AiSettingsScope({
    super.key,
    required AiSettings settings,
    required super.child,
  }) : super(notifier: settings);

  static AiSettings of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AiSettingsScope>();
    assert(scope != null, 'AiSettingsScope no encontrado');
    return scope!.notifier!;
  }
}

class _Root extends StatelessWidget {
  const _Root();

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    if (session.isRestoring) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    return session.isAuthenticated ? const HomeScreen() : const LoginScreen();
  }
}
