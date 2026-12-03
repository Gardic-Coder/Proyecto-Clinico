import 'package:flutter/widgets.dart';

import '../../privacy/privacy_settings.dart';

/// Expone [PrivacySettings] al árbol de widgets sin acoplarse a `main.dart`.
class PrivacySettingsScope extends InheritedNotifier<PrivacySettings> {
  const PrivacySettingsScope({
    super.key,
    required PrivacySettings settings,
    required super.child,
  }) : super(notifier: settings);

  static PrivacySettings? maybeOf(BuildContext context) {
    final scope =
        context.dependOnInheritedWidgetOfExactType<PrivacySettingsScope>();
    return scope?.notifier;
  }

  static PrivacySettings of(BuildContext context) {
    final settings = maybeOf(context);
    assert(settings != null, 'PrivacySettingsScope no encontrado');
    return settings!;
  }
}
