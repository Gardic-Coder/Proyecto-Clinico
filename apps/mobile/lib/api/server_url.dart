import 'package:flutter/foundation.dart';

/// Validación estricta de la URL base de la API (#124, SEC-03).
///
/// Reglas:
/// - Solo `https` contra el host de producción.
/// - `http` únicamente en builds debug y contra hosts locales de desarrollo
///   (`localhost`, `127.0.0.1`, `::1`, `10.0.2.2`).
/// - Se rechazan credenciales embebidas, query, fragment y cualquier path.
///
/// La allowlist es deliberadamente fija: un `--dart-define=API_BASE_URL=...`
/// no puede redirigir el tráfico a un servidor ajeno en release.
abstract final class ServerUrl {
  static const String productionHost = 'mednexo-api.gardic-coder.dev';
  static const String productionBaseUrl = 'https://$productionHost';

  static const Set<String> _debugHosts = {
    'localhost',
    '127.0.0.1',
    '::1',
    '10.0.2.2',
  };

  /// Devuelve la URL normalizada o `null` si no es aceptable.
  ///
  /// [allowInsecure] se inyecta para poder simular builds release en tests
  /// (`kDebugMode` es siempre `true` bajo `flutter test`).
  static String? validate(String raw, {required bool allowInsecure}) {
    var trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.contains(RegExp(r'[\x00-\x20\x7f]'))) return null;
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    if (trimmed.isEmpty) return null;

    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.host.isEmpty) return null;
    if (uri.userInfo.isNotEmpty) return null;
    if (uri.hasQuery || uri.hasFragment) return null;
    if (uri.path.isNotEmpty && uri.path != '/') return null;
    if (uri.scheme != 'https' && uri.scheme != 'http') return null;
    if (uri.scheme == 'http' && !allowInsecure) return null;
    if (!_isAllowedHost(uri.host, allowInsecure: allowInsecure)) return null;
    if (uri.hasPort && uri.port <= 0) return null;
    if (uri.scheme == 'https' && uri.hasPort && uri.port != 443) return null;

    final host = _formatHost(uri.host);
    if (uri.scheme == 'https') {
      return 'https://$host';
    }
    return 'http://$host:${uri.port}';
  }

  /// Igual que [validate], pero lanza [FormatException] con un mensaje seguro
  /// que nunca repite la entrada (podría contener credenciales).
  static String normalize(String raw, {bool allowInsecure = kDebugMode}) {
    final normalized = validate(raw, allowInsecure: allowInsecure);
    if (normalized == null) {
      throw const FormatException('URL del servidor no permitida');
    }
    return normalized;
  }

  /// Resuelve el valor compilado sin romper el arranque: si `API_BASE_URL` es
  /// inválido (por ejemplo `http://...` en release), usa producción.
  static String resolveOrDefault(
    String raw, {
    bool allowInsecure = kDebugMode,
  }) {
    final normalized = validate(raw, allowInsecure: allowInsecure);
    if (normalized != null) return normalized;
    // No se registra `raw`: podría contener credenciales.
    debugPrint('API_BASE_URL inválida; se usará $productionBaseUrl');
    return productionBaseUrl;
  }

  /// `scheme://host[:puerto]` sin credenciales, path, query ni fragment.
  /// Se usa en mensajes de error para no filtrar datos sensibles.
  static String safeOrigin(Uri uri) {
    final host = _formatHost(uri.host);
    if (host.isEmpty) return '';
    if (uri.hasPort) return '${uri.scheme}://$host:${uri.port}';
    return '${uri.scheme}://$host';
  }

  static bool _isAllowedHost(String host, {required bool allowInsecure}) {
    if (host == productionHost) return true;
    if (!allowInsecure) return false;
    return _debugHosts.contains(host);
  }

  static String _formatHost(String host) {
    final lower = host.toLowerCase();
    if (lower.contains(':')) return '[$lower]';
    return lower;
  }
}
