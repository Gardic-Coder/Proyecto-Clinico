/// Selecciona el bootstrap de la aplicación según la plataforma.
///
/// El compilador de Dart resuelve la exportación condicional en tiempo de
/// compilación. En web solo se incluye `app_bootstrap_web.dart`; en Android,
/// iOS y tests de VM se incluye `app_bootstrap_native.dart`.
library;

export 'app_bootstrap_native.dart'
    if (dart.library.js_interop) 'app_bootstrap_web.dart';
