import 'dart:io';

import '../../features/capture/capture_mode.dart';

/// Nombres canónicos de rutas de la aplicación.
class AppRoutes {
  const AppRoutes._();

  static const String root = '/';
  static const String login = '/login';
  static const String shell = '/shell';
  static const String capture = '/capture';
  static const String imageReview = '/capture/image-review';
  static const String aiSettings = '/settings/ai';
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
