import 'dart:io';

import '../../features/capture/capture_mode.dart';

/// Nombres canónicos de rutas de la aplicación.
class AppRoutes {
  const AppRoutes._();

  static const String root = '/';
  static const String login = '/login';
  static const String register = '/auth/register';
  static const String passwordRecovery = '/auth/recovery';
  static const String shell = '/shell';
  static const String capture = '/capture';
  static const String imageReview = '/capture/image-review';
  static const String aiSettings = '/settings/ai';
  static const String privacySettings = '/settings/privacy';
  static const String storageSettings = '/settings/storage';
  static const String account = '/settings/account';
  static const String changePassword = '/settings/account/change-password';
  static const String deleteAccount = '/settings/account/delete';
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
