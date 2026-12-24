import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../config.dart';
import 'models.dart';
import 'server_url.dart';

class ApiException implements Exception {
  ApiException(this.statusCode, this.code, this.message);

  final int statusCode;
  final String code;
  final String message;

  bool get isNetworkError => statusCode == 0;

  @override
  String toString() => message;
}

/// Cliente HTTP con refresco transparente del token de acceso y manejo de red.
class ApiClient {
  ApiClient({
    http.Client? httpClient,
    String? baseUrl,
    this.onTokensUpdated,
  })  : _http = httpClient ?? http.Client(),
        _baseUrl = ServerUrl.resolveOrDefault(baseUrl ?? AppConfig.apiBaseUrl);

  static const Duration _requestTimeout = Duration(seconds: 15);
  static const Duration _uploadTimeout = Duration(seconds: 60);

  final http.Client _http;
  String _baseUrl;
  Future<void> Function(Tokens tokens)? onTokensUpdated;

  String? _accessToken;
  String? _refreshToken;
  Future<void>? _refreshing;

  String get baseUrl => _baseUrl;
  String? get refreshToken => _refreshToken;

  /// Normaliza y valida la URL base. Lanza [FormatException] si el esquema,
  /// el host o el formato no están permitidos (#124, SEC-03).
  static String normalizeBaseUrl(String raw) => ServerUrl.normalize(raw);

  /// Aplica una URL base ya validada. Lanza [FormatException] si es inválida y
  /// deja intacta la URL actual.
  void setBaseUrl(String url) {
    _baseUrl = ServerUrl.normalize(url);
  }

  void restore({String? accessToken, String? refreshToken}) {
    _accessToken = accessToken;
    _refreshToken = refreshToken;
  }

  void clear() {
    _accessToken = null;
    _refreshToken = null;
  }

  Uri _uri(String path) => Uri.parse('$_baseUrl$path');

  /// Origen sin credenciales ni ruta para mensajes de error.
  String get _safeOrigin {
    final uri = Uri.tryParse(_baseUrl);
    if (uri == null) return ServerUrl.productionHost;
    final origin = ServerUrl.safeOrigin(uri);
    return origin.isEmpty ? ServerUrl.productionHost : origin;
  }

  Map<String, String> _headers({bool json = true}) => {
        if (json) 'Content-Type': 'application/json',
        if (_accessToken != null) 'Authorization': 'Bearer $_accessToken',
      };

  Future<http.Response> _run(
    Future<http.Response> Function() send, {
    Duration timeout = _requestTimeout,
  }) async {
    try {
      return await send().timeout(timeout);
    } on TimeoutException {
      throw ApiException(
        0,
        'timeout',
        'Tiempo de espera agotado al conectar con $_safeOrigin',
      );
    } on SocketException {
      throw ApiException(
        0,
        'network_unreachable',
        'No se pudo conectar al servidor ($_safeOrigin). Verifica tu conexión.',
      );
    } on http.ClientException {
      throw ApiException(
        0,
        'network_error',
        'Error de conexión con el servidor ($_safeOrigin).',
      );
    } on FormatException {
      throw ApiException(
        0,
        'invalid_url',
        'URL del servidor no permitida',
      );
    }
  }

  Future<Map<String, dynamic>> _decode(http.Response response) async {
    Map<String, dynamic> body;
    try {
      body = response.body.isEmpty
          ? <String, dynamic>{}
          : jsonDecode(response.body) as Map<String, dynamic>;
    } on FormatException {
      throw ApiException(
        response.statusCode,
        'invalid_response',
        'Respuesta inválida del servidor (${response.statusCode})',
      );
    }
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return body;
    }

    // El backend responde {"error":{"code":..,"message":..}}.
    var code = 'http_${response.statusCode}';
    var message = 'Error ${response.statusCode}';
    final error = body['error'];
    if (error is Map<String, dynamic>) {
      code = error['code'] as String? ?? code;
      message = error['message'] as String? ?? message;
    }
    throw ApiException(response.statusCode, code, message);
  }

  Future<void> healthCheck() async {
    final response = await _run(
      () => _http.get(_uri('/healthz')),
      timeout: const Duration(seconds: 5),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(
        response.statusCode,
        'unhealthy',
        'El servidor respondió con estado ${response.statusCode}',
      );
    }
  }

  Future<Tokens> register(String email, String password) async {
    final response = await _run(
      () => _http.post(
        _uri('/v1/auth/register'),
        headers: _headers(),
        body: jsonEncode({'email': email, 'password': password}),
      ),
    );
    final tokens = _tokensFrom(await _decode(response));
    _accessToken = tokens.accessToken;
    _refreshToken = tokens.refreshToken;
    return tokens;
  }

  Future<Tokens> login(String email, String password) async {
    final response = await _run(
      () => _http.post(
        _uri('/v1/auth/login'),
        headers: _headers(),
        body: jsonEncode({'email': email, 'password': password}),
      ),
    );
    final tokens = _tokensFrom(await _decode(response));
    _accessToken = tokens.accessToken;
    _refreshToken = tokens.refreshToken;
    return tokens;
  }

  /// Consulta los proveedores de autenticación habilitados en el servidor.
  Future<AuthProviders> authProviders() async {
    final response = await _run(
      () => _http.get(_uri('/v1/auth/providers')),
      timeout: const Duration(seconds: 5),
    );
    return AuthProviders.fromJson(await _decode(response));
  }

  /// Solicita un par `state` + `nonce` de un solo uso ligado al intento de
  /// login OAuth para prevenir replay y login CSRF (#133 / SEC-12).
  Future<({String state, String nonce, int expiresIn})>
      requestGoogleOAuthChallenge({
    String? deviceId,
    String? codeChallenge,
  }) async {
    final payload = <String, dynamic>{
      if (deviceId != null && deviceId.trim().isNotEmpty)
        'device_id': deviceId.trim(),
      if (codeChallenge != null && codeChallenge.trim().isNotEmpty) ...{
        'code_challenge': codeChallenge.trim(),
        'code_challenge_method': 'S256',
      },
    };
    final response = await _run(
      () => _http.post(
        _uri('/v1/auth/oauth/google/challenge'),
        headers: _headers(),
        body: jsonEncode(payload),
      ),
    );
    final data = await _decode(response);
    return (
      state: data['state'] as String? ?? '',
      nonce: data['nonce'] as String? ?? '',
      expiresIn: (data['expires_in'] as num?)?.toInt() ?? 300,
    );
  }

  /// Intercambia un `id_token` OIDC de Google + `nonce`/`state` de un solo uso
  /// por un par de JWT propios de MedNexo (`POST /v1/auth/oauth/google`).
  /// El `id_token` nunca se persiste (#133).
  Future<Tokens> loginWithGoogle(
    String idToken, {
    required String nonce,
    required String state,
    String? deviceId,
    String? codeVerifier,
  }) async {
    final payload = <String, dynamic>{
      'id_token': idToken,
      'nonce': nonce,
      'state': state,
      if (deviceId != null && deviceId.trim().isNotEmpty)
        'device_id': deviceId.trim(),
      if (codeVerifier != null && codeVerifier.trim().isNotEmpty)
        'code_verifier': codeVerifier.trim(),
    };
    final response = await _run(
      () => _http.post(
        _uri('/v1/auth/oauth/google'),
        headers: _headers(),
        body: jsonEncode(payload),
      ),
    );
    final tokens = _tokensFrom(await _decode(response));
    _accessToken = tokens.accessToken;
    _refreshToken = tokens.refreshToken;
    return tokens;
  }

  /// register/login responden `{user, tokens}`; refresh responde el par directo.
  Tokens _tokensFrom(Map<String, dynamic> body) {
    final tokens = body['tokens'];
    if (tokens is Map<String, dynamic>) return Tokens.fromJson(tokens);
    return Tokens.fromJson(body);
  }

  Future<void> _refresh() {
    return _refreshing ??= () async {
      final token = _refreshToken;
      if (token == null) {
        throw ApiException(401, 'unauthorized', 'Sesión expirada');
      }
      final response = await _run(
        () => _http.post(
          _uri('/v1/auth/refresh'),
          headers: _headers(),
          body: jsonEncode({'refresh_token': token}),
        ),
      );
      final tokens = Tokens.fromJson(await _decode(response));
      _accessToken = tokens.accessToken;
      _refreshToken = tokens.refreshToken;
      await onTokensUpdated?.call(tokens);
    }().whenComplete(() => _refreshing = null);
  }

  /// Determina si un HTTP 401 corresponde a un access token expirado/ausente
  /// (`unauthorized`) y por tanto amerita refresco, en lugar de un rechazo de
  /// credenciales explícitas como `invalid_credentials` o `reauth_required`.
  bool _shouldRefreshOn401(http.Response response) {
    if (response.statusCode != 401) return false;
    if (response.body.isEmpty) return true;
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) {
        final err = decoded['error'];
        if (err is Map<String, dynamic>) {
          final code = err['code'] as String?;
          if (code != null && code.isNotEmpty) {
            return code == 'unauthorized';
          }
        }
      }
    } on FormatException {
      return true;
    }
    return true;
  }

  /// Ejecuta una petición autenticada y reintenta una vez tras refrescar.
  Future<http.Response> _authed(
    Future<http.Response> Function() send,
  ) async {
    var response = await _run(send);
    if (_shouldRefreshOn401(response)) {
      await _refresh();
      response = await _run(send);
    }
    return response;
  }

  Future<User> me() async {
    final response = await _authed(
      () => _http.get(_uri('/v1/me'), headers: _headers()),
    );
    return User.fromJson(await _decode(response));
  }

  /// Cambia la contraseña de la cuenta actual y adopta el nuevo par de tokens
  /// emitido tras revocar el resto de sesiones activas.
  Future<Tokens> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final response = await _authed(
      () => _http.post(
        _uri('/v1/auth/change-password'),
        headers: _headers(),
        body: jsonEncode({
          'current_password': currentPassword,
          'new_password': newPassword,
        }),
      ),
    );
    final tokens = _tokensFrom(await _decode(response));
    _accessToken = tokens.accessToken;
    _refreshToken = tokens.refreshToken;
    await onTokensUpdated?.call(tokens);
    return tokens;
  }

  /// Elimina permanentemente la cuenta en el servidor (`DELETE /v1/me`).
  ///
  /// Para cuentas con contraseña local requiere [password]; para cuentas
  /// OAuth-only requiere [confirm] igual a `'DELETE'`.
  Future<void> deleteAccount({String? password, String? confirm}) async {
    final payload = <String, dynamic>{
      'password': ?password,
      'confirm': ?confirm,
    };
    final response = await _authed(
      () => _http.delete(
        _uri('/v1/me'),
        headers: _headers(),
        body: jsonEncode(payload),
      ),
    );
    if (response.statusCode >= 300) {
      await _decode(response);
    }
    clear();
  }

  /// Solicita el inicio de recuperación de contraseña según el contrato
  /// `auth-password-recovery.v1.schema.json` (Issue #97).
  Future<PasswordRecoveryResponse> requestPasswordRecovery(String email) async {
    final response = await _run(
      () => _http.post(
        _uri('/v1/auth/password-reset/request'),
        headers: _headers(),
        body: jsonEncode({'email': email}),
      ),
    );
    return PasswordRecoveryResponse.fromJson(await _decode(response));
  }

  /// Confirma la nueva contraseña con el código recibido por correo según el
  /// contrato `auth-password-recovery.v1.schema.json` (Issue #97).
  Future<void> confirmPasswordReset({
    required String email,
    required String token,
    required String newPassword,
  }) async {
    final response = await _run(
      () => _http.post(
        _uri('/v1/auth/password-reset/confirm'),
        headers: _headers(),
        body: jsonEncode({
          'email': email,
          'token': token,
          'new_password': newPassword,
        }),
      ),
    );
    await _decode(response);
  }

  Future<ServerCapabilities> capabilities() async {
    final response = await _authed(
      () => _http.get(_uri('/v1/capabilities'), headers: _headers()),
    );
    return ServerCapabilities.fromJson(await _decode(response));
  }

  /// Consulta el catálogo del paquete DLC offline (`GET /v1/dlc/catalog`, #56/#57).
  Future<DlcBundle> dlcCatalog() async {
    final response = await _authed(
      () => _http.get(_uri('/v1/dlc/catalog'), headers: _headers()),
    );
    return DlcBundle.fromJson(await _decode(response));
  }

  /// Abre una descarga streaming autenticada de un artefacto DLC, con soporte
  /// de reanudación mediante cabecera `Range` (#57). Nunca usa `HF_TOKEN`.
  Future<http.StreamedResponse> openDlcArtifactStream(
    String downloadPath, {
    int rangeStart = 0,
  }) async {
    Future<http.StreamedResponse> sendOnce() async {
      final req = http.Request('GET', _uri(downloadPath))
        ..headers.addAll(_headers(json: false));
      if (rangeStart > 0) {
        req.headers['Range'] = 'bytes=$rangeStart-';
      }
      try {
        return await _http.send(req).timeout(const Duration(seconds: 45));
      } on TimeoutException {
        throw ApiException(
          0,
          'timeout',
          'Tiempo de espera agotado al descargar el paquete DLC.',
        );
      } on SocketException {
        throw ApiException(
          0,
          'network_unreachable',
          'No se pudo conectar con $_safeOrigin para descargar el paquete DLC.',
        );
      } on http.ClientException {
        throw ApiException(
          0,
          'network_error',
          'Error de red al descargar el paquete DLC.',
        );
      }
    }

    var streamed = await sendOnce();
    if (streamed.statusCode == 401) {
      await streamed.stream.drain<void>();
      await _refresh();
      streamed = await sendOnce();
    }
    return streamed;
  }

  Future<DeidScanResult> deidScan(String text, {String mode = 'display'}) async {
    final response = await _authed(
      () => _http.post(
        _uri('/v1/deid/scan'),
        headers: _headers(),
        body: jsonEncode({'text': text, 'mode': mode}),
      ),
    );
    return DeidScanResult.fromJson(await _decode(response));
  }

  Future<Job> createJob({
    required String kind,
    required File file,
    required String filename,
    Map<String, dynamic>? options,
  }) async {
    Future<http.Response> sendMultipart() async {
      final request = http.MultipartRequest('POST', _uri('/v1/jobs'))
        ..headers.addAll(_headers(json: false))
        ..fields['kind'] = kind;
      if (options != null && options.isNotEmpty) {
        request.fields['options'] = jsonEncode(options);
      }
      request.files.add(await http.MultipartFile.fromPath(
        'file',
        file.path,
        filename: filename,
      ));
      final streamed = await request.send().timeout(_uploadTimeout);
      return http.Response.fromStream(streamed);
    }

    var response = await _run(sendMultipart, timeout: _uploadTimeout);
    if (response.statusCode == 401) {
      await _refresh();
      response = await _run(sendMultipart, timeout: _uploadTimeout);
    }
    return Job.fromJson(await _decode(response));
  }

  Future<Job> job(String id) async {
    final response = await _authed(
      () => _http.get(_uri('/v1/jobs/$id'), headers: _headers()),
    );
    return Job.fromJson(await _decode(response));
  }

  Future<void> deleteJob(String id) async {
    final response = await _authed(
      () => _http.delete(_uri('/v1/jobs/$id'), headers: _headers()),
    );
    if (response.statusCode >= 300) {
      await _decode(response);
    }
  }

  Future<void> logout() async {
    try {
      await _run(
        () => _http.post(
          _uri('/v1/auth/logout'),
          headers: _headers(),
          body: jsonEncode({'refresh_token': _refreshToken}),
        ),
        timeout: const Duration(seconds: 5),
      );
    } catch (_) {
      // El cierre de sesión local no debe fallar por la red.
    } finally {
      clear();
    }
  }

  /// Envía un lote de eventos de telemetría PII-free (`POST /v1/telemetry/events`).
  /// Falla de forma silenciosa (`false`) ante errores de red o falta de sesión.
  Future<bool> sendTelemetryEvents(List<Map<String, Object?>> events) async {
    if (_accessToken == null || events.isEmpty) return false;
    try {
      final resp = await _run(
        () => _http.post(
          _uri('/v1/telemetry/events'),
          headers: _headers(),
          body: jsonEncode({'events': events}),
        ),
        timeout: const Duration(seconds: 6),
      );
      return resp.statusCode >= 200 && resp.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  /// Espera a que el trabajo termine, consultando cada [AppConfig.pollInterval].
  Future<Job> waitForJob(String id, {void Function(Job)? onUpdate}) async {
    final deadline = DateTime.now().add(AppConfig.pollTimeout);
    while (true) {
      final current = await job(id);
      onUpdate?.call(current);
      if (current.status.isTerminal) return current;
      if (DateTime.now().isAfter(deadline)) {
        throw ApiException(408, 'timeout', 'El procesamiento tardó demasiado');
      }
      await Future<void>.delayed(AppConfig.pollInterval);
    }
  }

  void close() => _http.close();
}
