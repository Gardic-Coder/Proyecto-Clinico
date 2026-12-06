import 'package:flutter/material.dart';

import '../../api/api_client.dart';
import '../../app/state/app_scope.dart';
import '../../design_system/design_system.dart';
import '../auth/auth_validators.dart';

/// Pantalla para actualizar la contraseña de la cuenta actual.
///
/// Tras confirmar el cambio en `POST /v1/auth/change-password`, el backend
/// revoca el resto de sesiones activas y emite un nuevo par de tokens para
/// mantener abierta únicamente la sesión de este dispositivo.
class ChangePasswordScreen extends StatefulWidget {
  const ChangePasswordScreen({super.key});

  @override
  State<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends State<ChangePasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  final _currentPassword = TextEditingController();
  final _newPassword = TextEditingController();
  final _confirmPassword = TextEditingController();

  bool _busy = false;
  bool _obscureCurrent = true;
  bool _obscureNew = true;
  bool _obscureConfirm = true;
  String? _error;

  @override
  void dispose() {
    _currentPassword.dispose();
    _newPassword.dispose();
    _confirmPassword.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });

    final session = SessionScope.of(context);
    try {
      await session.changePassword(
        currentPassword: _currentPassword.text,
        newPassword: _newPassword.text,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Contraseña actualizada. Se cerraron las sesiones en otros dispositivos.',
          ),
        ),
      );
      Navigator.of(context).pop();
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
    final semantic = MedNexoSemanticColors.of(context);
    final newLen = _newPassword.text.length;
    final lengthOk = newLen >= AuthValidators.minPasswordLength &&
        newLen <= AuthValidators.maxPasswordLength;
    final differentOk = _newPassword.text.isNotEmpty &&
        _newPassword.text != _currentPassword.text;
    final matchOk = _confirmPassword.text.isNotEmpty &&
        _confirmPassword.text == _newPassword.text;

    return Scaffold(
      appBar: AppBar(title: const Text('Cambiar contraseña')),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: SingleChildScrollView(
            padding: AppSpacing.screenPadding,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: AppSpacing.authMaxWidth,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const AppInlineBanner(
                    tone: AppBannerTone.info,
                    message:
                        'Al cambiar tu contraseña se cerrarán automáticamente '
                        'las sesiones abiertas en otros dispositivos.',
                  ),
                  const SizedBox(height: AppSpacing.md),
                  AppSectionCard(
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    child: Form(
                      key: _formKey,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TextFormField(
                            controller: _currentPassword,
                            obscureText: _obscureCurrent,
                            autofillHints: const [AutofillHints.password],
                            textInputAction: TextInputAction.next,
                            onChanged: (_) => setState(() {}),
                            decoration: InputDecoration(
                              labelText: 'Contraseña actual',
                              prefixIcon: const Icon(Icons.lock_outline),
                              suffixIcon: IconButton(
                                tooltip:
                                    _obscureCurrent ? 'Mostrar' : 'Ocultar',
                                icon: Icon(
                                  _obscureCurrent
                                      ? Icons.visibility_off
                                      : Icons.visibility,
                                ),
                                onPressed: () => setState(
                                  () => _obscureCurrent = !_obscureCurrent,
                                ),
                              ),
                            ),
                            validator: AuthValidators.validateCurrentPassword,
                          ),
                          const SizedBox(height: AppSpacing.md),
                          TextFormField(
                            controller: _newPassword,
                            obscureText: _obscureNew,
                            autofillHints: const [AutofillHints.newPassword],
                            textInputAction: TextInputAction.next,
                            onChanged: (_) => setState(() {}),
                            decoration: InputDecoration(
                              labelText: 'Nueva contraseña',
                              prefixIcon: const Icon(Icons.key_outlined),
                              suffixIcon: IconButton(
                                tooltip: _obscureNew ? 'Mostrar' : 'Ocultar',
                                icon: Icon(
                                  _obscureNew
                                      ? Icons.visibility_off
                                      : Icons.visibility,
                                ),
                                onPressed: () => setState(
                                  () => _obscureNew = !_obscureNew,
                                ),
                              ),
                            ),
                            validator: (v) =>
                                AuthValidators.validateNewPasswordDifferent(
                              v,
                              currentPassword: _currentPassword.text,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.md),
                          TextFormField(
                            controller: _confirmPassword,
                            obscureText: _obscureConfirm,
                            autofillHints: const [AutofillHints.newPassword],
                            textInputAction: TextInputAction.done,
                            onChanged: (_) => setState(() {}),
                            onFieldSubmitted: (_) => _submit(),
                            decoration: InputDecoration(
                              labelText: 'Confirmar nueva contraseña',
                              prefixIcon: const Icon(Icons.key_outlined),
                              suffixIcon: IconButton(
                                tooltip:
                                    _obscureConfirm ? 'Mostrar' : 'Ocultar',
                                icon: Icon(
                                  _obscureConfirm
                                      ? Icons.visibility_off
                                      : Icons.visibility,
                                ),
                                onPressed: () => setState(
                                  () => _obscureConfirm = !_obscureConfirm,
                                ),
                              ),
                            ),
                            validator: (v) =>
                                AuthValidators.validatePasswordConfirmation(
                              v,
                              original: _newPassword.text,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          _HintLine(
                            met: lengthOk,
                            label: 'Entre 10 y 128 caracteres',
                            metColor: semantic.success,
                          ),
                          const SizedBox(height: AppSpacing.xxs),
                          _HintLine(
                            met: differentOk,
                            label: 'Diferente a la contraseña actual',
                            metColor: semantic.success,
                          ),
                          const SizedBox(height: AppSpacing.xxs),
                          _HintLine(
                            met: matchOk,
                            label: 'Ambas contraseñas coinciden',
                            metColor: semantic.success,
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
                            onPressed: _busy ? null : _submit,
                            style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(48),
                            ),
                            child: _busy
                                ? SizedBox(
                                    height: 20,
                                    width: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: theme.colorScheme.onPrimary,
                                    ),
                                  )
                                : const Text('Guardar nueva contraseña'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HintLine extends StatelessWidget {
  const _HintLine({
    required this.met,
    required this.label,
    required this.metColor,
  });

  final bool met;
  final String label;
  final Color metColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = met ? metColor : theme.colorScheme.onSurfaceVariant;
    return Row(
      children: [
        Icon(
          met ? Icons.check_circle_outline : Icons.radio_button_unchecked,
          size: 16,
          color: color,
        ),
        const SizedBox(width: AppSpacing.xs),
        Expanded(
          child: Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(color: color),
          ),
        ),
      ],
    );
  }
}
