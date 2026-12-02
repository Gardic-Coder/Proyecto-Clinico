import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../api/api_client.dart';
import '../../api/models.dart';

/// Estado de sesión de la aplicación.
///
/// Nota: el refresh token se guarda en SharedPreferences para que la app no
/// pida credenciales en cada arranque. En producción debe moverse a
/// flutter_secure_storage (Keystore) antes de manejar datos reales.
class Session extends ChangeNotifier {
  Session({
    ApiClient? client,
    User? initialUser,
    bool restoring = true,
  })  : api = client ?? ApiClient(),
        _user = initialUser,
        _email = initialUser?.email,
        _restoring = initialUser != null ? false : restoring {
    api.onTokensUpdated = _persistTokens;
  }

  final ApiClient api;

  static const _kAccess = 'mednexo.access_token';
  static const _kRefresh = 'mednexo.refresh_token';
  static const _kEmail = 'mednexo.email';
  static const _kServerUrl = 'mednexo.server_url';

  User? _user;
  String? _email;
  bool _restoring;
  String? _error;

  User? get user => _user;
  String? get email => _email;
  String? get error => _error;
  String get serverUrl => api.baseUrl;
  bool get isAuthenticated => _user != null;
  bool get isRestoring => _restoring;

  Future<void> restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedUrl = prefs.getString(_kServerUrl);
      if (savedUrl != null && savedUrl.trim().isNotEmpty) {
        api.setBaseUrl(savedUrl);
      }

      final access = prefs.getString(_kAccess);
      final refresh = prefs.getString(_kRefresh);
      _email = prefs.getString(_kEmail);

      if (refresh != null) {
        api.restore(accessToken: access, refreshToken: refresh);
        try {
          _user = await api.me();
        } on ApiException catch (e) {
          _error = e.message;
          if (!e.isNetworkError) {
            api.clear();
            await _clearStored();
          }
        } catch (e) {
          _error = 'No se pudo restaurar la sesión: $e';
        }
      }
    } finally {
      _restoring = false;
      notifyListeners();
    }
  }

  Future<void> updateServerUrl(String url) async {
    final normalized = ApiClient.normalizeBaseUrl(url);
    if (normalized.isEmpty) return;
    api.setBaseUrl(normalized);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kServerUrl, normalized);
    notifyListeners();
  }

  Future<void> checkServerHealth() => api.healthCheck();

  Future<void> login(String email, String password) async {
    _error = null;
    try {
      final tokens = await api.login(email.trim(), password);
      await _persist(tokens, email.trim());
      _user = await api.me();
      notifyListeners();
    } on ApiException catch (e) {
      _error = e.message;
      notifyListeners();
      rethrow;
    }
  }

  Future<void> register(String email, String password) async {
    _error = null;
    try {
      final tokens = await api.register(email.trim(), password);
      await _persist(tokens, email.trim());
      _user = await api.me();
      notifyListeners();
    } on ApiException catch (e) {
      _error = e.message;
      notifyListeners();
      rethrow;
    }
  }

  Future<void> logout() async {
    await api.logout();
    await _clearStored();
    _user = null;
    _error = null;
    notifyListeners();
  }

  Future<void> _persistTokens(Tokens tokens) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kAccess, tokens.accessToken);
    await prefs.setString(_kRefresh, tokens.refreshToken);
  }

  Future<void> _persist(Tokens tokens, String email) async {
    _email = email;
    await _persistTokens(tokens);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kEmail, email);
  }

  Future<void> _clearStored() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kAccess);
    await prefs.remove(_kRefresh);
    await prefs.remove(_kEmail);
  }

  @visibleForTesting
  String debugDump() => jsonEncode({'email': _email, 'auth': isAuthenticated});
}
