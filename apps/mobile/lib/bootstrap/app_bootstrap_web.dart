import 'package:flutter/widgets.dart';

import '../platform/platform_backend_factory.dart';
import '../web/web_shell.dart';

/// Bootstrap de PWA/Flutter Web.
///
/// La PWA no ejecuta IA local ni SQLCipher. El [PlatformBackend] web arranca con
/// almacenamiento neutro (sin Drift, `sqlite3`, `dart:io` ni
/// `flutter_secure_storage`) hasta que #250/#253 conecten IndexedDB/OPFS y la
/// nube ZK. La UI compartida llega en #249.
Widget buildMedNexoApp() =>
    MedNexoWebShell(backend: createPlatformBackend());
