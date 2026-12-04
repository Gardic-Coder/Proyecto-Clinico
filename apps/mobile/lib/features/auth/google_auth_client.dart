import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../../config.dart';

/// Excepción lanzada cuando el usuario cancela el selector de cuentas Google.
class GoogleAuthCancelledException implements Exception {
  const GoogleAuthCancelledException();
}

/// Excepción legible ante fallos de configuración o SDK de Google Sign-In.
class GoogleAuthException implements Exception {
  const GoogleAuthException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Abstracción desacoplada para solicitar un ID Token OIDC de Google y cerrar
/// la sesión del SDK sin acoplar `Session` ni los tests al plugin nativo.
abstract interface class GoogleAuthClient {
  bool get isConfigured;
  Future<String> requestIdToken();
  Future<void> signOut();
}

/// Implementación productiva sobre `google_sign_in` 7.x.
///
/// Usa `serverClientId` (Client ID **Web** de Google Cloud, nunca el Android
/// Client ID) para obtener un `idToken` verificable por `apps/api`.
class GoogleSignInClient implements GoogleAuthClient {
  GoogleSignInClient({
    String? serverClientId,
    this.signIn,
  }) : _serverClientId =
            (serverClientId ?? AppConfig.googleServerClientId).trim();

  final String _serverClientId;
  final GoogleSignIn? signIn;
  Future<void>? _initFuture;
  bool _initialized = false;

  @override
  bool get isConfigured => _serverClientId.isNotEmpty;

  GoogleSignIn get _sdk => signIn ?? GoogleSignIn.instance;

  Future<void> _ensureInitialized() async {
    if (!isConfigured) {
      throw const GoogleAuthException(
        'Falta configurar GOOGLE_SERVER_CLIENT_ID en la compilación.',
      );
    }
    if (_initialized) return;
    await (_initFuture ??= _sdk
        .initialize(serverClientId: _serverClientId)
        .then((_) => _initialized = true)
        .whenComplete(() => _initFuture = null));
  }

  @override
  Future<String> requestIdToken() async {
    await _ensureInitialized();
    try {
      final account = await _sdk.authenticate();
      final idToken = account.authentication.idToken?.trim();
      if (idToken == null || idToken.isEmpty) {
        throw const GoogleAuthException(
          'Google no devolvió un token de identidad válido.',
        );
      }
      return idToken;
    } on GoogleSignInException catch (e) {
      debugPrint(
        '[GoogleSignInClient] code=${e.code.name} description=${e.description}',
      );
      throw mapGoogleSignInException(e);
    }
  }

  /// Traduce una [GoogleSignInException] a [GoogleAuthCancelledException] solo
  /// cuando el usuario canceló voluntariamente el selector. En Android con
  /// Credential Manager (`google_sign_in` 7.x), errores de SHA-1, `serverClientId`
  /// inválido o falta de credenciales elegibles suelen llegar envueltos como
  /// `canceled` con una descripción técnica; esos casos deben mostrarse al usuario
  /// en lugar de silenciarse (#103).
  static Exception mapGoogleSignInException(GoogleSignInException e) {
    final desc = (e.description ?? '').trim();
    final lower = desc.toLowerCase();

    if (e.code == GoogleSignInExceptionCode.clientConfigurationError ||
        e.code == GoogleSignInExceptionCode.providerConfigurationError) {
      return const GoogleAuthException(
        'Error de configuración de Google Sign-In en esta compilación '
        '(revisa Web Client ID y firma SHA-1).',
      );
    }

    if (e.code == GoogleSignInExceptionCode.canceled ||
        e.code == GoogleSignInExceptionCode.interrupted) {
      final looksLikeConfigOrBackendFailure = lower.contains('28444') ||
          lower.contains('28436') ||
          lower.contains('[16]') ||
          lower.contains('[10]') ||
          lower.contains('developer_error') ||
          lower.contains('reauth') ||
          lower.contains('no credential') ||
          lower.contains('configuration') ||
          lower.contains('sha') ||
          lower.contains('client') ||
          lower.contains('blocked') ||
          lower.contains('network') ||
          lower.contains('timeout');
      if (looksLikeConfigOrBackendFailure) {
        return GoogleAuthException(
          'Google Sign-In rechazó la solicitud en este dispositivo. '
          'Verifica la configuración OAuth/SHA-1 ($desc).',
        );
      }
      return const GoogleAuthCancelledException();
    }

    final detail = desc.isNotEmpty ? ': $desc' : '';
    return GoogleAuthException(
      'No se pudo iniciar sesión con Google (${e.code.name}$detail).',
    );
  }

  @override
  Future<void> signOut() async {
    if (!isConfigured || !_initialized) return;
    try {
      await _sdk.signOut();
    } catch (_) {
      // El cierre de sesión de la app nunca debe bloquearse por Google SDK.
    }
  }
}
