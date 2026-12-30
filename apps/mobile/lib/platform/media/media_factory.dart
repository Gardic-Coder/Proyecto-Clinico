import 'platform_media.dart';

import 'platform_media_native.dart'
    if (dart.library.js_interop) 'platform_media_web.dart' as impl;

/// Construye el [PlatformMediaBundle] de la plataforma actual (#267).
PlatformMediaBundle createPlatformMediaBundle() =>
    impl.createPlatformMediaBundle();
