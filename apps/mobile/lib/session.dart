import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api/api_client.dart';
import 'api/models.dart';

/// Estado de sesión de la aplicación.
///
/// Nota: el refresh token se guarda en SharedPreferences para que la app no
/// pida credenciales en cada arranque. En producción debe moverse a
/// flutter_secure_storage (Keystore) antes de manejar datos reales.
class Session extends ChangeNotifier {
  Session({ApiClient? client}) : api = client ?? ApiClient();

  final ApiClient api;

  static const _kAccess = 'clinia.access_token';
  static const _kRefresh = 'clinia.refresh_token';
  static const _kEmail = 'clinia.email';

  User? _user;
  String? _email;
  bool _restoring = true;
  String? _error;

  User? get user => _user;
  String? get email => _email;
  String? get error => _error;
  bool get isAuthenticated => _user != null;
  bool get isRestoring => _restoring;

  Future<void> restore() async {
    final prefs = await SharedPreferences.getInstance();
    final access = prefs.getString(_kAccess);
    final refresh = prefs.getString(_kRefresh);
    _email = prefs.getString(_kEmail);

    if (refresh != null) {
      api.restore(accessToken: access, refreshToken: refresh);
      try {
        _user = await api.me();
      } on ApiException {
        api.clear();
        await _clearStored();
      }
    }
    _restoring = false;
    notifyListeners();
  }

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
    notifyListeners();
  }

  Future<void> _persist(Tokens tokens, String email) async {
    _email = email;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kAccess, tokens.accessToken);
    await prefs.setString(_kRefresh, tokens.refreshToken);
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
