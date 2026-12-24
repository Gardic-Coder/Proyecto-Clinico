import 'package:flutter/material.dart';

import '../../config.dart';
import '../../design_system/design_system.dart';
import '../../features/account/account_screen.dart';
import '../../features/account/change_password_screen.dart';
import '../../features/account/delete_account_screen.dart';
import '../../features/auth/login_screen.dart';
import '../../features/auth/password_recovery_screen.dart';
import '../../features/auth/register_screen.dart';
import '../../features/calculators/calculator_detail_screen.dart';
import '../../features/capture/capture_mode.dart';
import '../../features/capture/capture_screen.dart';
import '../../features/capture/image_review_screen.dart';
import '../../features/capture/page_train/page_train_models.dart';
import '../../features/capture/page_train/page_train_screen.dart';
import '../../features/notes/note_detail_screen.dart';
import '../../features/notes/note_editor_screen.dart';
import '../../features/notebook/notebook_screen.dart';
import '../../features/notebook/smart_notepad_screen.dart';
import '../../features/onboarding/privacy_onboarding_screen.dart';
import '../../features/patients/patient_timeline_screen.dart';
import '../../features/search/global_search_screen.dart';
import '../../features/settings/ai_pro_dlc_screen.dart';
import '../../features/settings/ai_settings_screen.dart';
import '../../features/settings/privacy_settings_screen.dart';
import '../../features/settings/storage_settings_screen.dart';
import '../../features/storage/storage_recovery_screen.dart';
import '../../features/templates/template_editor_screen.dart';
import '../../features/templates/template_format_classifier_screen.dart';
import '../../features/templates/template_preview_screen.dart';
import '../../platform/storage/clinical_storage.dart';
import '../../widgets/device_hardening_guard.dart';
import '../shell/app_shell.dart';
import '../state/app_scope.dart';
import '../state/navigation_state.dart';
import 'app_routes.dart';

/// Resultado de parsear un deep link o URL del navegador en un destino tipado.
class ParsedDeepLink {
  const ParsedDeepLink({
    required this.routeName,
    this.arguments,
    this.tab,
  });

  final String routeName;
  final Object? arguments;
  final AppTab? tab;
}

/// Enrutador explícito de la aplicación basado en `Navigator` y rutas nombradas.
///
/// Soporta rutas nombradas con argumentos tipados y deep links URL-safe
/// (`/notes/<id>`, `/notes/<id>/notebook`, `/patients/<id>`, `/templates/<id>`,
/// `/templates/<id>/boxes`, `/settings/ai-pro`, `/search`, `/tab/<key>`).
class AppRouter {
  const AppRouter({
    this.enableAiCapture = AppConfig.enableAiCapture,
    this.enableFirstRunOnboarding = false,
  });

  final bool enableAiCapture;
  final bool enableFirstRunOnboarding;

  /// Parsea una URI o path de deep link en un [ParsedDeepLink] tipado.
  /// Devuelve `null` si el path no corresponde a ningún patrón conocido.
  static ParsedDeepLink? parseDeepLink(String? rawLocation) {
    if (rawLocation == null || rawLocation.trim().isEmpty) return null;
    final uri = Uri.tryParse(rawLocation.trim());
    if (uri == null) return null;
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.isEmpty) {
      return const ParsedDeepLink(routeName: AppRoutes.root);
    }

    switch (segments.first) {
      case 'search':
        return const ParsedDeepLink(routeName: AppRoutes.globalSearch);
      case 'tab':
        if (segments.length == 2) {
          final tab = AppTab.fromStorageKey(segments[1]);
          if (tab != null) {
            return ParsedDeepLink(routeName: AppRoutes.shell, tab: tab);
          }
        }
        return null;
      case 'notes':
        if (segments.length == 2 &&
            segments[1] != 'detail' &&
            segments[1] != 'editor' &&
            segments[1] != 'notebook' &&
            segments[1] != 'smart-notepad') {
          return ParsedDeepLink(
            routeName: AppRoutes.noteDetail,
            arguments: NoteDetailRouteArgs(noteId: segments[1]),
          );
        }
        if (segments.length == 3) {
          final noteId = segments[1];
          if (segments[2] == 'edit') {
            return ParsedDeepLink(
              routeName: AppRoutes.noteEditor,
              arguments: NoteEditorRouteArgs(noteId: noteId),
            );
          }
          if (segments[2] == 'notebook') {
            return ParsedDeepLink(
              routeName: AppRoutes.notebook,
              arguments: NotebookRouteArgs(noteId: noteId),
            );
          }
        }
        return null;
      case 'patients':
        if (segments.length == 2 && segments[1] != 'timeline') {
          return ParsedDeepLink(
            routeName: AppRoutes.patientTimeline,
            arguments: PatientTimelineRouteArgs(patientId: segments[1]),
          );
        }
        return null;
      case 'templates':
        if (segments.length == 2 &&
            segments[1] != 'editor' &&
            segments[1] != 'preview' &&
            segments[1] != 'format-classifier') {
          return ParsedDeepLink(
            routeName: AppRoutes.templatePreview,
            arguments: TemplatePreviewRouteArgs(templateId: segments[1]),
          );
        }
        if (segments.length == 3) {
          final tplId = segments[1];
          if (segments[2] == 'edit') {
            return ParsedDeepLink(
              routeName: AppRoutes.templateEditor,
              arguments: TemplateEditorRouteArgs(templateId: tplId),
            );
          }
          if (segments[2] == 'boxes' || segments[2] == 'classifier') {
            return ParsedDeepLink(
              routeName: AppRoutes.templateFormatClassifier,
              arguments: TemplateFormatClassifierRouteArgs(templateId: tplId),
            );
          }
        }
        return null;
      case 'settings':
        if (segments.length == 2 && segments[1] == 'dlc') {
          return const ParsedDeepLink(routeName: AppRoutes.aiProDlc);
        }
        return null;
      default:
        return null;
    }
  }

  Route<dynamic> onGenerateRoute(RouteSettings incomingSettings) {
    final settings = _resolveDeepLinkIfNeeded(incomingSettings);
    switch (settings.name) {
      case AppRoutes.root:
      case null:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => RootGate(
            enableAiCapture: enableAiCapture,
            enableFirstRunOnboarding: enableFirstRunOnboarding,
          ),
        );

      case AppRoutes.login:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const LoginScreen(),
        );

      case AppRoutes.register:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const RegisterScreen(),
        );

      case AppRoutes.passwordRecovery:
        final initialEmail =
            settings.arguments is String ? settings.arguments as String : null;
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => PasswordRecoveryScreen(initialEmail: initialEmail),
        );

      case AppRoutes.shell:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => AppShell(enableAiCapture: enableAiCapture),
        );

      case AppRoutes.globalSearch:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => GlobalSearchScreen(
            enableAiCapture: enableAiCapture,
          ),
        );

      case AppRoutes.noteDetail:
        final args = settings.arguments;
        if (args is! NoteDetailRouteArgs) {
          return MaterialPageRoute<NoteDetailResult>(
            settings: settings,
            builder: (_) => const _RouteErrorScreen(
              message: 'Falta el identificador de la nota a mostrar.',
            ),
          );
        }
        return MaterialPageRoute<NoteDetailResult>(
          settings: settings,
          builder: (_) => ClinicalScreenSecureGuard(
            child: NoteDetailScreen(noteId: args.noteId),
          ),
        );

      case AppRoutes.noteEditor:
        final args = settings.arguments;
        final editorArgs =
            args is NoteEditorRouteArgs ? args : const NoteEditorRouteArgs();
        return MaterialPageRoute<String>(
          settings: settings,
          builder: (_) => ClinicalScreenSecureGuard(
            child: NoteEditorScreen(
              noteId: editorArgs.noteId,
              templateId: editorArgs.templateId,
              patientId: editorArgs.patientId,
              resumeAutosaveDraft: editorArgs.resumeAutosaveDraft,
              initialText: editorArgs.initialText,
              initialTitle: editorArgs.initialTitle,
              initialTextSource: editorArgs.initialTextSource,
            ),
          ),
        );

      case AppRoutes.notebook:
        final args = settings.arguments;
        final notebookArgs =
            args is NotebookRouteArgs ? args : const NotebookRouteArgs();
        return MaterialPageRoute<bool>(
          settings: settings,
          builder: (_) => ClinicalScreenSecureGuard(
            child: NotebookScreen(
              noteId: notebookArgs.noteId,
              templateId: notebookArgs.templateId,
              patientId: notebookArgs.patientId,
              initialTitle: notebookArgs.initialTitle,
              initialFragments: notebookArgs.initialFragments,
              initialFieldMap: notebookArgs.initialFieldMap,
              initialPiiMapping: notebookArgs.initialPiiMapping,
              initialUsedServer: notebookArgs.initialUsedServer,
            ),
          ),
        );

      case AppRoutes.smartNotepad:
        final args = settings.arguments;
        final padArgs = args is SmartNotepadRouteArgs
            ? args
            : const SmartNotepadRouteArgs();
        return MaterialPageRoute<bool>(
          settings: settings,
          builder: (_) => ClinicalScreenSecureGuard(
            child: SmartNotepadScreen(
              noteId: padArgs.noteId,
              templateId: padArgs.templateId,
              patientId: padArgs.patientId,
              initialTitle: padArgs.initialTitle,
              initialText: padArgs.initialText,
            ),
          ),
        );

      case AppRoutes.patientTimeline:
        final args = settings.arguments;
        if (args is! PatientTimelineRouteArgs) {
          return MaterialPageRoute<void>(
            settings: settings,
            builder: (_) => const _RouteErrorScreen(
              message: 'Falta el identificador del paciente.',
            ),
          );
        }
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => ClinicalScreenSecureGuard(
            child: PatientTimelineScreen(patientId: args.patientId),
          ),
        );

      case AppRoutes.templateEditor:
        final args = settings.arguments;
        final tplArgs = args is TemplateEditorRouteArgs
            ? args
            : const TemplateEditorRouteArgs();
        return MaterialPageRoute<TemplateEditorResult>(
          settings: settings,
          builder: (_) => TemplateEditorScreen(templateId: tplArgs.templateId),
        );

      case AppRoutes.templateFormatClassifier:
        final args = settings.arguments;
        if (args is! TemplateFormatClassifierRouteArgs) {
          return MaterialPageRoute<bool>(
            settings: settings,
            builder: (_) => const _RouteErrorScreen(
              message: 'Falta el identificador de la plantilla a editar.',
            ),
          );
        }
        return MaterialPageRoute<bool>(
          settings: settings,
          builder: (_) =>
              TemplateFormatClassifierScreen(templateId: args.templateId),
        );

      case AppRoutes.templatePreview:
        final args = settings.arguments;
        if (args is! TemplatePreviewRouteArgs) {
          return MaterialPageRoute<void>(
            settings: settings,
            builder: (_) => const _RouteErrorScreen(
              message: 'Falta el identificador de la plantilla a mostrar.',
            ),
          );
        }
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => TemplatePreviewScreen(templateId: args.templateId),
        );

      case AppRoutes.calculatorDetail:
        final args = settings.arguments;
        if (args is! CalculatorDetailRouteArgs) {
          return MaterialPageRoute<void>(
            settings: settings,
            builder: (_) => const _RouteErrorScreen(
              message: 'Falta la definición de la calculadora a abrir.',
            ),
          );
        }
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => CalculatorDetailScreen(
            definition: args.definition,
            favorites: args.favorites,
          ),
        );

      case AppRoutes.capture:
        final args = settings.arguments;
        final initialMode = args is CaptureRouteArgs
            ? args.initialMode
            : CaptureMode.image;
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (context) => CaptureScreen(
            initialMode: initialMode,
            onOpenAiSettings: () =>
                Navigator.of(context).pushNamed(AppRoutes.aiSettings),
            onReviewImage: (ctx, file, filename) =>
                Navigator.of(ctx).pushNamed<ImageReviewResult>(
              AppRoutes.imageReview,
              arguments: ImageReviewRouteArgs(
                sourceFile: file,
                filename: filename,
              ),
            ),
          ),
        );

      case AppRoutes.pageTrain:
        return MaterialPageRoute<PageTrainResult>(
          settings: settings,
          builder: (_) => const PageTrainScreen(),
        );

      case AppRoutes.imageReview:
        final args = settings.arguments;
        if (args is! ImageReviewRouteArgs) {
          return MaterialPageRoute<ImageReviewResult>(
            settings: settings,
            builder: (_) => const _RouteErrorScreen(
              message: 'Faltan los parámetros de la imagen a revisar.',
            ),
          );
        }
        return MaterialPageRoute<ImageReviewResult>(
          settings: settings,
          builder: (_) => ImageReviewScreen(
            sourceFile: args.sourceFile,
            filename: args.filename,
          ),
        );

      case AppRoutes.aiSettings:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const AiSettingsScreen(),
        );

      case AppRoutes.aiProDlc:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const AiProDlcScreen(),
        );

      case AppRoutes.privacySettings:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const PrivacySettingsScreen(),
        );

      case AppRoutes.privacyOnboarding:
        return MaterialPageRoute<bool>(
          settings: settings,
          builder: (_) => const PrivacyOnboardingScreen(),
        );

      case AppRoutes.storageSettings:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const StorageSettingsScreen(),
        );

      case AppRoutes.account:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const AccountScreen(),
        );

      case AppRoutes.changePassword:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const ChangePasswordScreen(),
        );

      case AppRoutes.deleteAccount:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const DeleteAccountScreen(),
        );

      default:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => _RouteErrorScreen(
            message: 'Ruta no encontrada: ${settings.name}',
          ),
        );
    }
  }

  RouteSettings _resolveDeepLinkIfNeeded(RouteSettings settings) {
    final name = settings.name;
    if (name == null || settings.arguments != null) return settings;
    final parsed = parseDeepLink(name);
    if (parsed == null) return settings;
    if (parsed.routeName == name && parsed.arguments == null) return settings;
    return RouteSettings(
      name: parsed.routeName,
      arguments: parsed.arguments ?? settings.arguments,
    );
  }
}

/// Guardia raíz que alterna entre carga, acceso y shell principal según sesión.
class RootGate extends StatelessWidget {
  const RootGate({
    super.key,
    this.enableAiCapture = AppConfig.enableAiCapture,
    this.enableFirstRunOnboarding = false,
  });

  final bool enableAiCapture;
  final bool enableFirstRunOnboarding;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final storage = StorageScope.maybeOf(context);
    final privacy = PrivacySettingsScope.maybeOf(context);

    if (storage != null && storage.hasDecryptionError) {
      return StorageRecoveryScreen(storage: storage);
    }
    if (session.isRestoring ||
        (storage != null && storage.status == StorageStatus.initializing)) {
      return const Scaffold(
        body: AppLoadingState(
          message: 'Preparando tu espacio clínico',
          subtitle: 'Verificando sesión y cifrado local...',
        ),
      );
    }
    if (!session.isAuthenticated) {
      return const LoginScreen();
    }
    if (enableFirstRunOnboarding &&
        privacy != null &&
        privacy.isLoaded &&
        !privacy.onboardingCompleted) {
      return const PrivacyOnboardingScreen();
    }
    return AppShell(enableAiCapture: enableAiCapture);
  }
}

class _RouteErrorScreen extends StatelessWidget {
  const _RouteErrorScreen({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final canPop = Navigator.of(context).canPop();
    return Scaffold(
      appBar: AppBar(title: const Text('Navegación')),
      body: AppErrorState(
        icon: Icons.explore_off_outlined,
        title: 'No se pudo abrir esta vista',
        message: message,
        secondaryLabel: canPop ? 'Volver' : null,
        onSecondary: canPop ? () => Navigator.of(context).pop() : null,
      ),
    );
  }
}
