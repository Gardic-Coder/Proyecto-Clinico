import 'dart:io';

import '../../ai/field_mapping.dart';
import '../../calculators/models/calculator_definition.dart';
import '../../features/calculators/calculator_favorites_controller.dart';
import '../../features/capture/capture_mode.dart';
import '../../templates/models/note_fragment.dart';
import '../../templates/models/note_models.dart';

/// Nombres canónicos de rutas de la aplicación.
class AppRoutes {
  const AppRoutes._();

  static const String root = '/';
  static const String login = '/login';
  static const String register = '/auth/register';
  static const String passwordRecovery = '/auth/recovery';
  static const String shell = '/shell';
  static const String globalSearch = '/search';
  static const String noteDetail = '/notes/detail';
  static const String noteEditor = '/notes/editor';
  static const String notebook = '/notes/notebook';
  static const String smartNotepad = '/notes/smart-notepad';
  static const String patientTimeline = '/patients/timeline';
  static const String templateEditor = '/templates/editor';
  static const String templateFormatClassifier = '/templates/format-classifier';
  static const String templatePreview = '/templates/preview';
  static const String calculatorDetail = '/calculators/detail';
  static const String capture = '/capture';
  static const String pageTrain = '/capture/page-train';
  static const String imageReview = '/capture/image-review';
  static const String aiSettings = '/settings/ai';
  static const String aiProDlc = '/settings/ai-pro';
  static const String privacySettings = '/settings/privacy';
  static const String privacyOnboarding = '/onboarding/privacy';
  static const String storageSettings = '/settings/storage';
  static const String account = '/settings/account';
  static const String changePassword = '/settings/account/change-password';
  static const String deleteAccount = '/settings/account/delete';
}

/// Argumentos requeridos para la ruta [AppRoutes.noteDetail].
class NoteDetailRouteArgs {
  const NoteDetailRouteArgs({required this.noteId});

  final String noteId;
}

/// Argumentos opcionales para la ruta [AppRoutes.noteEditor].
class NoteEditorRouteArgs {
  const NoteEditorRouteArgs({
    this.noteId,
    this.templateId,
    this.patientId,
    this.resumeAutosaveDraft = false,
    this.initialText,
    this.initialTitle,
    this.initialTextSource,
  });

  final String? noteId;
  final String? templateId;
  final String? patientId;
  final bool resumeAutosaveDraft;
  final String? initialText;
  final String? initialTitle;
  final NoteValueSource? initialTextSource;
}

/// Argumentos opcionales para la ruta [AppRoutes.notebook].
class NotebookRouteArgs {
  const NotebookRouteArgs({
    this.noteId,
    this.templateId,
    this.patientId,
    this.initialTitle,
    this.initialFragments,
    this.initialFieldMap,
    this.initialPiiMapping,
    this.initialUsedServer = false,
  });

  final String? noteId;
  final String? templateId;
  final String? patientId;
  final String? initialTitle;
  final List<NoteFragment>? initialFragments;
  final FieldMapResult? initialFieldMap;
  final Map<String, String>? initialPiiMapping;
  final bool initialUsedServer;
}

/// Argumentos opcionales para [AppRoutes.smartNotepad].
class SmartNotepadRouteArgs {
  const SmartNotepadRouteArgs({
    this.noteId,
    this.templateId,
    this.patientId,
    this.initialTitle,
    this.initialText,
  });

  final String? noteId;
  final String? templateId;
  final String? patientId;
  final String? initialTitle;
  final String? initialText;
}

/// Argumentos requeridos para la ruta [AppRoutes.patientTimeline].
class PatientTimelineRouteArgs {
  const PatientTimelineRouteArgs({required this.patientId});

  final String patientId;
}

/// Argumentos opcionales para la ruta [AppRoutes.templateEditor].
class TemplateEditorRouteArgs {
  const TemplateEditorRouteArgs({this.templateId});

  /// `null` indica creación de nueva plantilla; si se provee, edita una
  /// plantilla de usuario existente.
  final String? templateId;
}

/// Argumentos requeridos para la ruta [AppRoutes.templateFormatClassifier].
class TemplateFormatClassifierRouteArgs {
  const TemplateFormatClassifierRouteArgs({required this.templateId});

  final String templateId;
}

/// Argumentos requeridos para la ruta [AppRoutes.templatePreview].
class TemplatePreviewRouteArgs {
  const TemplatePreviewRouteArgs({required this.templateId});

  final String templateId;
}

/// Argumentos opcionales para la ruta [AppRoutes.capture].
class CaptureRouteArgs {
  const CaptureRouteArgs({this.initialMode = CaptureMode.image});

  final CaptureMode initialMode;
}

/// Argumentos requeridos para la ruta [AppRoutes.imageReview].
class ImageReviewRouteArgs {
  const ImageReviewRouteArgs({
    required this.sourceFile,
    required this.filename,
  });

  final File sourceFile;
  final String filename;
}

/// Argumentos requeridos para la ruta [AppRoutes.calculatorDetail].
class CalculatorDetailRouteArgs {
  const CalculatorDetailRouteArgs({
    required this.definition,
    this.favorites,
  });

  final CalculatorDefinition definition;
  final CalculatorFavoritesController? favorites;
}
