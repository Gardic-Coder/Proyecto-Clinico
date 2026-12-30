import 'dart:async';

/// Gestor de sesión web segura para PWA (#256):
/// - Mantiene el `access_token` estrictamente en RAM (nunca en `localStorage`,
///   `IndexedDB` ni `CacheStorage`).
/// - El `refresh_token` vive exclusivamente en la cookie `HttpOnly; Secure; SameSite`
///   gestionada por el navegador (`credentials: include`).
/// - Inyecta `X-Client-Platform: pwa` y `X-CSRF-Token` (double-submit desde
///   cookie `mednexo_csrf`) en solicitudes mutantes.
/// - Aplica timeout configurable por inactividad borrando el estado en memoria.
class PwaWebSessionManager {
  PwaWebSessionManager({
    Duration inactivityTimeout = const Duration(minutes: 30),
    this.onInactivityTimeout,
    DateTime Function()? clock,
  })  : _inactivityTimeout = inactivityTimeout,
        _clock = clock ?? DateTime.now;

  Duration _inactivityTimeout;
  final void Function()? onInactivityTimeout;
  final DateTime Function() _clock;

  String? _accessToken;
  DateTime? _lastActivity;
  Timer? _idleTimer;

  String? get accessToken => _accessToken;
  bool get hasActiveToken => _accessToken != null && _accessToken!.isNotEmpty;
  Duration get inactivityTimeout => _inactivityTimeout;

  /// Actualiza el access token en RAM y reinicia el temporizador de inactividad.
  void setAccessToken(String token, {Duration? inactivityTimeout}) {
    if (inactivityTimeout != null && inactivityTimeout > Duration.zero) {
      _inactivityTimeout = inactivityTimeout;
    }
    _accessToken = token.trim().isEmpty ? null : token.trim();
    recordActivity();
  }

  /// Registra actividad del usuario y reprograma el bloqueo/cierre por inactividad.
  void recordActivity() {
    if (!hasActiveToken) return;
    _lastActivity = _clock();
    _idleTimer?.cancel();
    _idleTimer = Timer(_inactivityTimeout, () {
      clear();
      onInactivityTimeout?.call();
    });
  }

  /// Devuelve `true` si la sesión superó el umbral de inactividad configurado.
  bool isIdleExpired() {
    if (!hasActiveToken || _lastActivity == null) return false;
    return _clock().difference(_lastActivity!) >= _inactivityTimeout;
  }

  /// Construye cabeceras PWA con `X-Client-Platform: pwa` y `X-CSRF-Token`.
  Map<String, String> buildHeaders({
    String? csrfToken,
    bool includeAuth = true,
  }) {
    final headers = <String, String>{
      'X-Client-Platform': 'pwa',
    };
    if (includeAuth && hasActiveToken) {
      headers['Authorization'] = 'Bearer $_accessToken';
    }
    if (csrfToken != null && csrfToken.trim().isNotEmpty) {
      headers['X-CSRF-Token'] = csrfToken.trim();
    }
    return headers;
  }

  /// Extrae la cookie legible `mednexo_csrf` de una cadena `document.cookie`.
  static String? extractCsrfCookie(String documentCookie) {
    for (final rawPart in documentCookie.split(';')) {
      final part = rawPart.trim();
      if (part.startsWith('mednexo_csrf=')) {
        final value = part.substring('mednexo_csrf='.length).trim();
        return value.isEmpty ? null : value;
      }
    }
    return null;
  }

  /// Limpia completamente el access token de RAM y cancela el temporizador.
  void clear() {
    _idleTimer?.cancel();
    _idleTimer = null;
    _accessToken = null;
    _lastActivity = null;
  }

  void dispose() => clear();
}
