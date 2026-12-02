import 'package:flutter/widgets.dart';

import '../../ai/ai_settings.dart';
import 'navigation_state.dart';
import 'session.dart';

/// Contenedor raíz que expone el estado base compartido (sesión, ajustes y
/// navegación) a toda la aplicación sin acoplarse a `main.dart`.
class AppScope extends StatelessWidget {
  const AppScope({
    super.key,
    required this.session,
    required this.aiSettings,
    required this.navigation,
    required this.child,
  });

  final Session session;
  final AiSettings aiSettings;
  final NavigationState navigation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SessionScope(
      session: session,
      child: AiSettingsScope(
        settings: aiSettings,
        child: NavigationScope(
          navigation: navigation,
          child: child,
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

class NavigationScope extends InheritedNotifier<NavigationState> {
  const NavigationScope({
    super.key,
    required NavigationState navigation,
    required super.child,
  }) : super(notifier: navigation);

  static NavigationState of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<NavigationScope>();
    assert(scope != null, 'NavigationScope no encontrado');
    return scope!.notifier!;
  }
}
