import 'package:http/http.dart' as http;

import 'tls_pinning.dart';

/// En PWA/web el pinning SPKI está fuera de alcance: el navegador gestiona la
/// confianza TLS mediante el trust store del sistema (#151).
http.Client createPinnedHttpClient(TlsPinEvaluator evaluator) {
  return http.Client();
}
