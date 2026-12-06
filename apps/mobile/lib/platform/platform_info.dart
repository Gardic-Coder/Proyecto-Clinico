/// Indica si la compilación actual es Flutter Web.
library;

import 'platform_info_native.dart'
    if (dart.library.js_interop) 'platform_info_web.dart' as impl;

const bool isWebPlatform = impl.isWebPlatform;
