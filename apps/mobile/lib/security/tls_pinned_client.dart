/// Fábrica condicional de `http.Client` con pinning SPKI en nativo y cliente
/// estándar del navegador en PWA (#151).
library;

export 'tls_pinned_client_web.dart'
    if (dart.library.io) 'tls_pinned_client_native.dart';
