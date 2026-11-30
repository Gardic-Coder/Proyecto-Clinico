import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../config.dart';
import 'models.dart';

class ApiException implements Exception {
  ApiException(this.statusCode, this.code, this.message);

  final int statusCode;
  final String code;
  final String message;

  @override
  String toString() => message;
}

/// Cliente HTTP mínimo con refresco transparente del token de acceso.
class ApiClient {
  ApiClient({http.Client? httpClient, String? baseUrl})
      : _http = httpClient ?? http.Client(),
        _baseUrl = baseUrl ?? AppConfig.apiBaseUrl;

  final http.Client _http;
  final String _baseUrl;

  String? _accessToken;
  String? _refreshToken;
  Future<void>? _refreshing;

  String? get refreshToken => _refreshToken;

  void restore({String? accessToken, String? refreshToken}) {
    _accessToken = accessToken;
    _refreshToken = refreshToken;
  }

  void clear() {
    _accessToken = null;
    _refreshToken = null;
  }

  Uri _uri(String path) => Uri.parse('$_baseUrl$path');

  Map<String, String> _headers({bool json = true}) => {
        if (json) 'Content-Type': 'application/json',
        if (_accessToken != null) 'Authorization': 'Bearer $_accessToken',
      };

  Future<Map<String, dynamic>> _decode(http.Response response) async {
    final body = response.body.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(response.body) as Map<String, dynamic>;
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

  Future<Tokens> register(String email, String password) async {
    final response = await _http.post(
      _uri('/v1/auth/register'),
      headers: _headers(),
      body: jsonEncode({'email': email, 'password': password}),
    );
    final tokens = _tokensFrom(await _decode(response));
    _accessToken = tokens.accessToken;
    _refreshToken = tokens.refreshToken;
    return tokens;
  }

  Future<Tokens> login(String email, String password) async {
    final response = await _http.post(
      _uri('/v1/auth/login'),
      headers: _headers(),
      body: jsonEncode({'email': email, 'password': password}),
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
      final response = await _http.post(
        _uri('/v1/auth/refresh'),
        headers: _headers(),
        body: jsonEncode({'refresh_token': token}),
      );
      final tokens = Tokens.fromJson(await _decode(response));
      _accessToken = tokens.accessToken;
      _refreshToken = tokens.refreshToken;
    }().whenComplete(() => _refreshing = null);
  }

  /// Ejecuta una petición autenticada y reintenta una vez tras refrescar.
  Future<http.Response> _authed(
    Future<http.Response> Function() send,
  ) async {
    var response = await send();
    if (response.statusCode == 401) {
      await _refresh();
      response = await send();
    }
    return response;
  }

  Future<User> me() async {
    final response = await _authed(
      () => _http.get(_uri('/v1/me'), headers: _headers()),
    );
    return User.fromJson(await _decode(response));
  }

  Future<Job> createJob({
    required String kind,
    required File file,
    required String filename,
  }) async {
    final request = http.MultipartRequest('POST', _uri('/v1/jobs'))
      ..headers.addAll(_headers(json: false))
      ..fields['kind'] = kind
      ..files.add(await http.MultipartFile.fromPath(
        'file',
        file.path,
        filename: filename,
      ));

    var streamed = await request.send();
    if (streamed.statusCode == 401) {
      await _refresh();
      final retry = http.MultipartRequest('POST', _uri('/v1/jobs'))
        ..headers.addAll(_headers(json: false))
        ..fields['kind'] = kind
        ..files.add(await http.MultipartFile.fromPath(
          'file',
          file.path,
          filename: filename,
        ));
      streamed = await retry.send();
    }

    final response = await http.Response.fromStream(streamed);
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
      await _http.post(
        _uri('/v1/auth/logout'),
        headers: _headers(),
        body: jsonEncode({'refresh_token': _refreshToken}),
      );
    } catch (_) {
      // El cierre de sesión local no debe fallar por la red.
    } finally {
      clear();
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
