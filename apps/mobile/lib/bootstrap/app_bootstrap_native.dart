import 'package:flutter/widgets.dart';

import '../app/app.dart';
import '../platform/platform_backend_factory.dart';

/// Bootstrap de Android/iOS: usa la app completa con almacenamiento cifrado
/// local, IA on-device y DLC.
Widget buildMedNexoApp() => MedNexoApp(
      backend: createPlatformBackend(),
      enableFirstRunOnboarding: true,
    );
