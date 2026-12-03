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
      if (e.code == GoogleSignInExceptionCode.canceled ||
          e.code == GoogleSignInExceptionCode.interrupted) {
        throw const GoogleAuthCancelledException();
      }
      if (e.code == GoogleSignInExceptionCode.clientConfigurationError ||
          e.code == GoogleSignInExceptionCode.providerConfigurationError) {
        throw const GoogleAuthException(
          'Error de configuración de Google Sign-In en esta compilación.',
        );
      }
      throw GoogleAuthException(
        'No se pudo iniciar sesión con Google (${e.code.name}).',
      );
    }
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
