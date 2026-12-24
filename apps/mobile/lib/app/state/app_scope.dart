import 'package:flutter/widgets.dart';

import '../../ai/ai_settings.dart';
import '../../ai/dlc/dlc_manager.dart';
import '../../ai/rag/offline_rag_engine.dart';
import '../../design_system/theme/theme_controller.dart';
import '../../features/updates/app_update_controller.dart';
import '../../patients/state/active_patient_controller.dart';
import '../../platform/storage/clinical_storage.dart';
import '../../privacy/privacy_settings.dart';
import '../../security/device_hardening.dart';
import 'navigation_state.dart';
import 'privacy_settings_scope.dart';
import 'session.dart';
import 'theme_scope.dart';

export 'privacy_settings_scope.dart';
export 'theme_scope.dart';

/// Contenedor raíz que expone el estado base compartido (sesión, ajustes,
/// privacidad, tema, navegación y almacenamiento clínico) a toda la aplicación
/// sin acoplarse a `main.dart` ni a una implementación concreta de plataforma.
class AppScope extends StatelessWidget {
  const AppScope({
    super.key,
    required this.session,
    required this.aiSettings,
    required this.navigation,
    this.theme,
    this.privacy,
    this.storage,
    this.storageUsage,
    this.tempFileCleaner,
    this.deviceHardening,
    this.activePatient,
    this.dlcManager,
    this.ragEngine,
    this.appUpdate,
    required this.child,
  });

  final Session session;
  final AiSettings aiSettings;
  final NavigationState navigation;
  final ThemeController? theme;
  final PrivacySettings? privacy;
  final ClinicalStorage? storage;
  final StorageUsage? storageUsage;
  final TempFileCleaner? tempFileCleaner;
  final DeviceHardeningController? deviceHardening;
  final ActivePatientController? activePatient;
  final DlcManager? dlcManager;
  final OfflineRagEngine? ragEngine;
  final AppUpdateController? appUpdate;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    Widget content = NavigationScope(
      navigation: navigation,
      child: child,
    );

    if (storage != null) {
      content = StorageScope(
        storage: storage!,
        child: content,
      );
    }

    if (storageUsage != null) {
      content = StorageUsageScope(
        usage: storageUsage!,
        child: content,
      );
    }

    if (tempFileCleaner != null) {
      content = TempFileCleanerScope(
        cleaner: tempFileCleaner!,
        child: content,
      );
    }

    if (deviceHardening != null) {
      content = DeviceHardeningScope(
        controller: deviceHardening!,
        child: content,
      );
    }

    if (activePatient != null) {
      content = ActivePatientScope(
        controller: activePatient!,
        child: content,
      );
    }

    if (privacy != null) {
      content = PrivacySettingsScope(
        settings: privacy!,
        child: content,
      );
    }

    if (theme != null) {
      content = ThemeScope(
        controller: theme!,
        child: content,
      );
    }

    if (ragEngine != null) {
      content = RagEngineScope(
        engine: ragEngine!,
        child: content,
      );
    }

    if (dlcManager != null) {
      content = DlcScope(
        manager: dlcManager!,
        child: content,
      );
    }

    if (appUpdate != null) {
      content = AppUpdateScope(
        controller: appUpdate!,
        child: content,
      );
    }

    return SessionScope(
      session: session,
      child: AiSettingsScope(
        settings: aiSettings,
        child: content,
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

class StorageScope extends InheritedNotifier<ClinicalStorage> {
  const StorageScope({
    super.key,
    required ClinicalStorage storage,
    required super.child,
  }) : super(notifier: storage);

  static ClinicalStorage? maybeOf(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<StorageScope>();
    return scope?.notifier;
  }

  static ClinicalStorage of(BuildContext context) {
    final controller = maybeOf(context);
    assert(controller != null, 'StorageScope no encontrado');
    return controller!;
  }
}

class StorageUsageScope extends InheritedWidget {
  const StorageUsageScope({
    super.key,
    required this.usage,
    required super.child,
  });

  final StorageUsage usage;

  static StorageUsage? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<StorageUsageScope>()
        ?.usage;
  }

  @override
  bool updateShouldNotify(StorageUsageScope oldWidget) =>
      usage != oldWidget.usage;
}

class TempFileCleanerScope extends InheritedWidget {
  const TempFileCleanerScope({
    super.key,
    required this.cleaner,
    required super.child,
  });

  final TempFileCleaner cleaner;

  static TempFileCleaner? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<TempFileCleanerScope>()
        ?.cleaner;
  }

  @override
  bool updateShouldNotify(TempFileCleanerScope oldWidget) =>
      cleaner != oldWidget.cleaner;
}

class DeviceHardeningScope
    extends InheritedNotifier<DeviceHardeningController> {
  const DeviceHardeningScope({
    super.key,
    required DeviceHardeningController controller,
    required super.child,
  }) : super(notifier: controller);

  static DeviceHardeningController? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<DeviceHardeningScope>()
        ?.notifier;
  }
}

class ActivePatientScope extends InheritedNotifier<ActivePatientController> {
  const ActivePatientScope({
    super.key,
    required ActivePatientController controller,
    required super.child,
  }) : super(notifier: controller);

  static ActivePatientController? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<ActivePatientScope>()
        ?.notifier;
  }

  static ActivePatientController of(BuildContext context) {
    final controller = maybeOf(context);
    assert(controller != null, 'ActivePatientScope no encontrado');
    return controller!;
  }
}

class DlcScope extends InheritedNotifier<DlcManager> {
  const DlcScope({
    super.key,
    required DlcManager manager,
    required super.child,
  }) : super(notifier: manager);

  static DlcManager? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<DlcScope>()
        ?.notifier;
  }
}

class RagEngineScope extends InheritedWidget {
  const RagEngineScope({
    super.key,
    required this.engine,
    required super.child,
  });

  final OfflineRagEngine engine;

  static OfflineRagEngine? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<RagEngineScope>()
        ?.engine;
  }

  @override
  bool updateShouldNotify(RagEngineScope oldWidget) =>
      engine != oldWidget.engine;
}

class AppUpdateScope extends InheritedNotifier<AppUpdateController> {
  const AppUpdateScope({
    super.key,
    required AppUpdateController controller,
    required super.child,
  }) : super(notifier: controller);

  static AppUpdateController? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<AppUpdateScope>()
        ?.notifier;
  }
}
