import 'package:flutter/widgets.dart';

import 'bootstrap/app_bootstrap.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Acota el caché de bitmaps decodificados para mantener el presupuesto de RAM
  // en teléfonos de 4 GB cuando convive con SQLCipher y ONNX Runtime (#219).
  PaintingBinding.instance.imageCache
    ..maximumSize = 80
    ..maximumSizeBytes = 50 << 20;
  runApp(buildMedNexoApp());
}
