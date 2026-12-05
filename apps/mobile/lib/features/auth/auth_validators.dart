import '../../api/api_client.dart';

/// Validadores y mensajes de error de autenticación alineados con `apps/api`.
abstract final class AuthValidators {
  static const int minPasswordLength = 10;
  static const int maxPasswordLength = 128;
  static const int maxEmailLength = 254;

  static String? validateEmail(String? value) {
    final v = value?.trim() ?? '';
    if (v.isEmpty || v.length > maxEmailLength) {
      return 'Correo inválido';
    }
    final at = v.lastIndexOf('@');
    if (at <= 0 || at >= v.length - 1 || v.contains(' ')) {
      return 'Correo inválido';
    }
    final domain = v.substring(at + 1);
    if (!domain.contains('.') ||
        domain.startsWith('.') ||
        domain.endsWith('.')) {
      return 'Correo inválido';
    }
    return null;
  }

  static String? validatePassword(String? value) {
    final v = value ?? '';
    if (v.length < minPasswordLength) {
      return 'Mínimo $minPasswordLength caracteres';
    }
    if (v.length > maxPasswordLength) {
      return 'Máximo $maxPasswordLength caracteres';
    }
    return null;
  }

  static String? validateCurrentPassword(String? value) {
    final v = value ?? '';
    if (v.isEmpty) {
      return 'Ingresa tu contraseña actual';
    }
    if (v.length > maxPasswordLength) {
      return 'Contraseña inválida';
    }
    return null;
  }

  static String? validateNewPasswordDifferent(
    String? value, {
    required String currentPassword,
  }) {
    final base = validatePassword(value);
    if (base != null) return base;
    if (value == currentPassword) {
      return 'La nueva contraseña debe ser diferente a la actual';
    }
    return null;
  }

  static String? validatePasswordConfirmation(
    String? value, {
    required String original,
  }) {
    final v = value ?? '';
    if (v.isEmpty) {
      return 'Confirma la contraseña';
    }
    if (v != original) {
      return 'Las contraseñas no coinciden';
    }
    return null;
  }

  static String? validateResetToken(String? value) {
    final v = value?.trim() ?? '';
    if (v.length < 6) {
      return 'Ingresa el código recibido por correo';
    }
    return null;
  }

  static String? validateDeleteConfirmation(String? value) {
    if ((value?.trim() ?? '') != 'DELETE') {
      return 'Escribe DELETE exactamente para confirmar';
    }
    return null;
  }

  /// Traduce códigos de error conocidos del backend en mensajes accionables.
  static String friendlyError(ApiException error) {
    return switch (error.code) {
      'invalid_credentials' => error.message.isNotEmpty
          ? error.message
          : 'Correo o contraseña incorrectos.',
      'email_taken' =>
        'Ya existe una cuenta registrada con ese correo. Inicia sesión.',
      'not_invited' =>
        'Tu correo aún no está habilitado para la beta cerrada.',
      'account_exists' =>
        'Este correo ya está registrado con contraseña; inicia sesión con tu contraseña.',
      'oauth_disabled' =>
        'El inicio de sesión con Google no está habilitado en este servidor.',
      'email_not_verified' =>
        'Tu correo de Google no está verificado.',
      'invalid_token' =>
        'No se pudo validar tu sesión de Google. Inténtalo de nuevo.',
      'account_disabled' =>
        'Esta cuenta está deshabilitada. Contacta al administrador.',
      'same_password' => 'La nueva contraseña debe ser diferente a la actual.',
      'password_not_set' =>
        'Esta cuenta usa un proveedor externo y no tiene contraseña local.',
      'reauth_required' =>
        'Por seguridad, cierra sesión y vuelve a entrar antes de eliminar la cuenta.',
      'invalid_or_expired_token' =>
        'El código es incorrecto o ha caducado. Solicita uno nuevo.',
      'password_reset_locked' =>
        'Demasiados intentos con este código. Solicita uno nuevo más tarde.',
      'rate_limited' =>
        'Demasiados intentos seguidos. Espera un momento e inténtalo de nuevo.',
      'service_unavailable' =>
        'El servicio no está disponible en este momento. Inténtalo más tarde.',
      _ => error.message,
    };
  }
}
