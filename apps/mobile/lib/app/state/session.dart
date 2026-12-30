import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../api/api_client.dart';
import '../../api/models.dart';
import '../../features/auth/google_auth_client.dart';
import '../../platform/secure/secure_store.dart';
import '../../platform/secure/secure_store_factory.dart';

/// Estado de sesión de la aplicación.
///
/// Los tokens de sesión (`access_token`, `refresh_token`) se custodian en
/// Android Keystore vía [SecureKeyValueStore] (`flutter_secure_storage`), con
/// migración transparente one-shot desde `SharedPreferences` para instalaciones
/// previas (ADR 0005 §2.2 y ADR 0009 §5).
class Session extends ChangeNotifier {
  Session({
    ApiClient? client,
    SecureKeyValueStore? secureStore,
    GoogleAuthClient? googleAuth,
    User? initialUser,
    bool restoring = true,
    this.onLogoutCleanup,
  })  : api = client ?? ApiClient(),
        _secureStore = secureStore ?? createSecretKeyValueStore(),
        _googleAuth = googleAuth ?? GoogleSignInClient(),
        _user = initialUser,
        _email = initialUser?.email,
        _restoring = initialUser != null ? false : restoring {
    api.onTokensUpdated = _persistTokens;
  }

  final ApiClient api;
  final SecureKeyValueStore _secureStore;
  final GoogleAuthClient _googleAuth;

  /// Callback opcional ejecutado en `logout()` y `deleteAccount()` para
  /// purgar archivos temporales, caché web y buffers efímeros PII (#32).
  Future<void> Function()? onLogoutCleanup;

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
  bool get isGoogleSignInConfigured => _googleAuth.isConfigured;

  Future<void> restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedUrl = prefs.getString(_kServerUrl);
      if (savedUrl != null && savedUrl.trim().isNotEmpty) {
        try {
          api.setBaseUrl(savedUrl);
          if (api.baseUrl != savedUrl) {
            await prefs.setString(_kServerUrl, api.baseUrl);
          }
        } on FormatException {
          // URL persistida inválida (http, host ajeno o credenciales):
          // se descarta y se mantiene el default de producción (#124).
          await prefs.remove(_kServerUrl);
        }
      }

      var access = await _secureStore.read(_kAccess);
      var refresh = await _secureStore.read(_kRefresh);
      _email = prefs.getString(_kEmail);

      // Migración one-shot desde SharedPreferences heredado hacia Keystore.
      if (refresh == null) {
        final legacyAccess = prefs.getString(_kAccess);
        final legacyRefresh = prefs.getString(_kRefresh);
        if (legacyRefresh != null) {
          access = legacyAccess;
          refresh = legacyRefresh;
          if (legacyAccess != null) {
            await _secureStore.write(_kAccess, legacyAccess);
          }
          await _secureStore.write(_kRefresh, legacyRefresh);
          await prefs.remove(_kAccess);
          await prefs.remove(_kRefresh);
        }
      } else if (prefs.containsKey(_kAccess) || prefs.containsKey(_kRefresh)) {
        // Limpia cualquier residuo plano heredado si ya existen en Keystore.
        await prefs.remove(_kAccess);
        await prefs.remove(_kRefresh);
      }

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

  /// Cambia el servidor solo si la URL pasa la validación de #124. Lanza
  /// [FormatException] y no persiste nada si es inválida.
  Future<void> updateServerUrl(String url) async {
    final normalized = ApiClient.normalizeBaseUrl(url);
    api.setBaseUrl(normalized);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kServerUrl, normalized);
    notifyListeners();
  }

  Future<void> checkServerHealth() => api.healthCheck();

  Future<AuthProviders> fetchAuthProviders() => api.authProviders();

  Future<void> loginWithGoogle() async {
    _error = null;
    final codeVerifier = GoogleSignInClient.generateCryptoNonce(byteLength: 36);
    final codeChallenge = GoogleSignInClient.pkceCodeChallenge(codeVerifier);
    try {
      final challenge = await api.requestGoogleOAuthChallenge(
        codeChallenge: codeChallenge,
      );
      final idToken = await _googleAuth.requestIdToken(nonce: challenge.nonce);
      final tokens = await api.loginWithGoogle(
        idToken,
        nonce: challenge.nonce,
        state: challenge.state,
        codeVerifier: codeVerifier,
      );
      final user = await api.me();
      await _persist(tokens, user.email);
      _user = user;
      notifyListeners();
    } on ApiException catch (e) {
      await _safeGoogleSignOut();
      _error = e.message;
      notifyListeners();
      rethrow;
    } catch (_) {
      await _safeGoogleSignOut();
      rethrow;
    }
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
    await _safeGoogleSignOut();
    await _clearStored();
    _user = null;
    _error = null;
    notifyListeners();
    await _runLogoutCleanup();
  }

  Future<void> refreshProfile() async {
    _error = null;
    try {
      final fresh = await api.me();
      _user = fresh;
      _email = fresh.email;
      notifyListeners();
    } on ApiException catch (e) {
      _error = e.message;
      notifyListeners();
      rethrow;
    }
  }

  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    _error = null;
    try {
      final tokens = await api.changePassword(
        currentPassword: currentPassword,
        newPassword: newPassword,
      );
      await _persistTokens(tokens);
      notifyListeners();
    } on ApiException catch (e) {
      _error = e.message;
      notifyListeners();
      rethrow;
    }
  }

  Future<void> deleteAccount({String? password, String? confirm}) async {
    _error = null;
    try {
      await api.deleteAccount(password: password, confirm: confirm);
      await _safeGoogleSignOut();
      await _clearStored();
      _user = null;
      _email = null;
      notifyListeners();
      unawaited(_runLogoutCleanup());
    } on ApiException catch (e) {
      _error = e.message;
      notifyListeners();
      rethrow;
    }
  }

  Future<void> _safeGoogleSignOut() async {
    try {
      await _googleAuth.signOut();
    } catch (_) {
      // No bloquea logout ni limpieza local si Google SDK no está activo.
    }
  }

  Future<void> _runLogoutCleanup() async {
    final cleanup = onLogoutCleanup;
    if (cleanup == null) return;
    try {
      await cleanup();
    } catch (_) {
      // Mejor esfuerzo: no debe bloquear el cierre de sesión.
    }
  }

  Future<PasswordRecoveryResponse> requestPasswordRecovery(String email) {
    return api.requestPasswordRecovery(email.trim());
  }

  Future<void> confirmPasswordReset({
    required String email,
    required String token,
    required String newPassword,
  }) {
    return api.confirmPasswordReset(
      email: email.trim(),
      token: token.trim(),
      newPassword: newPassword,
    );
  }

  Future<void> _persistTokens(Tokens tokens) async {
    await _secureStore.write(_kAccess, tokens.accessToken);
    await _secureStore.write(_kRefresh, tokens.refreshToken);
    // Garantiza que nunca queden copias planas en SharedPreferences.
    final prefs = await SharedPreferences.getInstance();
    if (prefs.containsKey(_kAccess) || prefs.containsKey(_kRefresh)) {
      await prefs.remove(_kAccess);
      await prefs.remove(_kRefresh);
    }
  }

  Future<void> _persist(Tokens tokens, String email) async {
    _email = email;
    await _persistTokens(tokens);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kEmail, email);
  }

  Future<void> _clearStored() async {
    await _secureStore.delete(_kAccess);
    await _secureStore.delete(_kRefresh);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kAccess);
    await prefs.remove(_kRefresh);
    await prefs.remove(_kEmail);
  }

  @visibleForTesting
  String debugDump() => jsonEncode({'email': _email, 'auth': isAuthenticated});
}
