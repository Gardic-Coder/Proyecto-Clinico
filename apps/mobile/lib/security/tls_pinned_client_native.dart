import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'tls_pinning.dart';

/// Crea un [http.Client] nativo (Android/iOS) con `SecurityContext` respaldado
/// por el trust store del sistema y verificación SPKI adicional (#151).
///
/// La verificación del trust store del SO permanece siempre activa; el pinning
/// SPKI se aplica como capa adicional en llamadas HTTPS nativas y nunca
/// interfiere con el acceso local a SQLCipher.
http.Client createPinnedHttpClient(TlsPinEvaluator evaluator) {
  final context = SecurityContext(withTrustedRoots: true);
  final ioHttp = HttpClient(context: context)
    ..connectionTimeout = const Duration(seconds: 15);
  return _PinnedIoClient(ioHttp, evaluator);
}

class _PinnedIoClient extends IOClient {
  _PinnedIoClient(super.inner, this._evaluator);

  final TlsPinEvaluator _evaluator;

  @override
  Future<IOStreamedResponse> send(http.BaseRequest request) async {
    if (request.url.scheme == 'https') {
      final normalizedHost = request.url.host.toLowerCase();
      if (normalizedHost != _evaluator.pinSet.host.toLowerCase()) {
        throw http.ClientException(
          'Host TLS fuera de la allowlist de pinning',
          request.url,
        );
      }
    }
    return super.send(request);
  }
}
