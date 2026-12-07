import 'package:flutter/material.dart';

import '../../api/api_client.dart';
import '../../app/state/app_scope.dart';
import '../../config.dart';
import '../../design_system/design_system.dart';
import 'auth_validators.dart';

/// Pantalla de recuperación de contraseña alineada al contrato
/// `packages/contracts/schemas/auth-password-recovery.v1.schema.json`.
///
/// Mientras [enablePasswordRecovery] sea `false` (pendiente del servicio de
/// correo en backend, Issue #97), presenta el flujo previsto e informa de
/// forma explícita que estará disponible próximamente. Al habilitar el flag,
/// conecta directamente contra `POST /v1/auth/password-reset/request` y
/// `POST /v1/auth/password-reset/confirm` sin reescribir la pantalla.
class PasswordRecoveryScreen extends StatefulWidget {
  const PasswordRecoveryScreen({
    super.key,
    this.initialEmail,
    this.enablePasswordRecovery = AppConfig.enablePasswordRecovery,
  });

  final String? initialEmail;
  final bool enablePasswordRecovery;

  @override
  State<PasswordRecoveryScreen> createState() => _PasswordRecoveryScreenState();
}

enum _RecoveryStep { request, confirm, done }

class _PasswordRecoveryScreenState extends State<PasswordRecoveryScreen> {
  final _requestFormKey = GlobalKey<FormState>();
  final _confirmFormKey = GlobalKey<FormState>();

  late final TextEditingController _email;
  final _token = TextEditingController();
  final _newPassword = TextEditingController();
  final _confirmPassword = TextEditingController();

  _RecoveryStep _step = _RecoveryStep.request;
  bool _busy = false;
  bool _obscureNew = true;
  bool _obscureConfirm = true;
  bool _serverEnabled = false;
  bool _checkedServer = false;
  String? _infoMessage;
  String? _error;

  bool get _isRecoveryEnabled => widget.enablePasswordRecovery || _serverEnabled;

  @override
  void initState() {
    super.initState();
    _email = TextEditingController(text: widget.initialEmail ?? '');
    _serverEnabled = widget.enablePasswordRecovery;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_checkedServer && !widget.enablePasswordRecovery) {
      _checkedServer = true;
      _probeServerCapability();
    }
  }

  Future<void> _probeServerCapability() async {
    final session = SessionScope.of(context);
    try {
      final providers = await session.fetchAuthProviders();
      if (!mounted) return;
      if (providers.passwordReset != _serverEnabled) {
        setState(() => _serverEnabled = providers.passwordReset);
      }
    } catch (_) {
      // Silencioso: si el servidor no responde o aún no expone password_reset,
      // mantenemos el estado de aviso "Disponible próximamente".
    }
  }

  @override
  void dispose() {
    _email.dispose();
    _token.dispose();
    _newPassword.dispose();
    _confirmPassword.dispose();
    super.dispose();
  }

  Future<void> _requestReset() async {
    if (!_requestFormKey.currentState!.validate()) return;
    if (!_isRecoveryEnabled) return;

    setState(() {
      _busy = true;
      _error = null;
    });

    final session = SessionScope.of(context);
    try {
      final result = await session.requestPasswordRecovery(_email.text);
      if (!mounted) return;
      setState(() {
        _infoMessage = result.message;
        _step = _RecoveryStep.confirm;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = AuthValidators.friendlyError(e));
    } catch (e) {
      if (mounted) setState(() => _error = 'Error inesperado: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmReset() async {
    if (!_confirmFormKey.currentState!.validate()) return;

    setState(() {
      _busy = true;
      _error = null;
    });

    final session = SessionScope.of(context);
    try {
      await session.confirmPasswordReset(
        email: _email.text,
        token: _token.text,
        newPassword: _newPassword.text,
      );
      if (!mounted) return;
      setState(() {
        _step = _RecoveryStep.done;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = AuthValidators.friendlyError(e));
    } catch (e) {
      if (mounted) setState(() => _error = 'Error inesperado: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(title: const Text('Recuperar contraseña')),
      body: Stack(
        children: [
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 200,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      scheme.primaryContainer.withValues(
                        alpha: isDark ? 0.16 : 0.36,
                      ),
                      scheme.primaryContainer.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: AppSpacing.authMaxWidth,
                  ),
                  child: switch (_step) {
                    _RecoveryStep.request => _buildRequestStep(theme, scheme),
                    _RecoveryStep.confirm => _buildConfirmStep(theme, scheme),
                    _RecoveryStep.done => _buildDoneStep(theme, scheme),
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRequestStep(ThemeData theme, ColorScheme scheme) {
    final enabled = _isRecoveryEnabled;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Align(
          alignment: Alignment.centerLeft,
          child: AppIconBadge(
            icon: Icons.lock_reset_outlined,
            size: 48,
            iconSize: 24,
            useGradient: true,
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          'Restablece el acceso a tu cuenta',
          style: theme.textTheme.headlineSmall,
        ),
        const SizedBox(height: AppSpacing.xxs),
        Text(
          'Ingresa tu correo registrado para recibir un token temporal de '
          'recuperación y definir una nueva contraseña.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        if (!enabled) ...[
          const SizedBox(height: AppSpacing.md),
          const AppInlineBanner(
            tone: AppBannerTone.info,
            title: 'Disponible próximamente',
            message:
                'El envío automático de tokens por correo se activará en la '
                'próxima actualización del servidor. Tus notas clínicas '
                'permanecen cifradas de forma segura en este dispositivo.',
          ),
        ],
        const SizedBox(height: AppSpacing.lg),
        AppSectionCard(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Form(
            key: _requestFormKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: _email,
                  enabled: enabled && !_busy,
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.email],
                  textInputAction: TextInputAction.done,
                  onFieldSubmitted: (_) => _requestReset(),
                  decoration: const InputDecoration(
                    labelText: 'Correo registrado',
                    prefixIcon: Icon(Icons.alternate_email),
                  ),
                  validator: AuthValidators.validateEmail,
                ),
                if (_error != null) ...[
                  const SizedBox(height: AppSpacing.md),
                  AppInlineBanner(
                    message: _error!,
                    tone: AppBannerTone.error,
                  ),
                ],
                const SizedBox(height: AppSpacing.lg),
                FilledButton(
                  onPressed: (enabled && !_busy) ? _requestReset : null,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                  child: _busy
                      ? const SizedBox(
                          height: 20,
                          width: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(
                          enabled
                              ? 'Enviar token de recuperación'
                              : 'Recuperación próximamente',
                        ),
                ),
                const SizedBox(height: AppSpacing.xs),
                TextButton(
                  onPressed:
                      _busy ? null : () => Navigator.of(context).maybePop(),
                  child: const Text('Volver a iniciar sesión'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildConfirmStep(ThemeData theme, ColorScheme scheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Ingresa tu token y nueva contraseña',
          style: theme.textTheme.headlineSmall,
        ),
        const SizedBox(height: AppSpacing.md),
        if (_infoMessage != null) ...[
          AppInlineBanner(
            message: _infoMessage!,
            tone: AppBannerTone.success,
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        AppSectionCard(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Form(
            key: _confirmFormKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: _token,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'Token de recuperación',
                    prefixIcon: Icon(Icons.vpn_key_outlined),
                  ),
                  validator: AuthValidators.validateResetToken,
                ),
                const SizedBox(height: AppSpacing.md),
                TextFormField(
                  controller: _newPassword,
                  obscureText: _obscureNew,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: 'Nueva contraseña',
                    prefixIcon: const Icon(Icons.lock_outline),
                    suffixIcon: IconButton(
                      tooltip: _obscureNew ? 'Mostrar' : 'Ocultar',
                      icon: Icon(
                        _obscureNew ? Icons.visibility_off : Icons.visibility,
                      ),
                      onPressed: () =>
                          setState(() => _obscureNew = !_obscureNew),
                    ),
                  ),
                  validator: AuthValidators.validatePassword,
                ),
                const SizedBox(height: AppSpacing.md),
                TextFormField(
                  controller: _confirmPassword,
                  obscureText: _obscureConfirm,
                  textInputAction: TextInputAction.done,
                  onFieldSubmitted: (_) => _confirmReset(),
                  decoration: InputDecoration(
                    labelText: 'Confirmar nueva contraseña',
                    prefixIcon: const Icon(Icons.lock_outline),
                    suffixIcon: IconButton(
                      tooltip: _obscureConfirm ? 'Mostrar' : 'Ocultar',
                      icon: Icon(
                        _obscureConfirm
                            ? Icons.visibility_off
                            : Icons.visibility,
                      ),
                      onPressed: () =>
                          setState(() => _obscureConfirm = !_obscureConfirm),
                    ),
                  ),
                  validator: (v) =>
                      AuthValidators.validatePasswordConfirmation(
                    v,
                    original: _newPassword.text,
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: AppSpacing.md),
                  AppInlineBanner(
                    message: _error!,
                    tone: AppBannerTone.error,
                  ),
                ],
                const SizedBox(height: AppSpacing.lg),
                FilledButton(
                  onPressed: _busy ? null : _confirmReset,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                  child: _busy
                      ? const SizedBox(
                          height: 20,
                          width: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Restablecer contraseña'),
                ),
                const SizedBox(height: AppSpacing.xs),
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                            _step = _RecoveryStep.request;
                            _error = null;
                          }),
                  child: const Text('Cambiar correo'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDoneStep(ThemeData theme, ColorScheme scheme) {
    return AppSectionCard(
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const AppInlineBanner(
            tone: AppBannerTone.success,
            title: 'Contraseña restablecida',
            message:
                'Ya puedes iniciar sesión con tu nueva contraseña. Las sesiones '
                'anteriores en otros dispositivos fueron cerradas.',
          ),
          const SizedBox(height: AppSpacing.lg),
          FilledButton(
            onPressed: () => Navigator.of(context).maybePop(),
            child: const Text('Volver a iniciar sesión'),
          ),
        ],
      ),
    );
  }
}
