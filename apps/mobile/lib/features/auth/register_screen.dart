import 'package:flutter/material.dart';

import '../../api/api_client.dart';
import '../../app/state/app_scope.dart';
import '../../design_system/design_system.dart';
import 'auth_validators.dart';

/// Pantalla de registro con correo, contraseña y confirmación.
class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirmPassword = TextEditingController();

  bool _busy = false;
  bool _obscurePassword = true;
  bool _obscureConfirm = true;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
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
      await session.register(_email.text, _password.text);
      if (mounted) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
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
    final semantic = MedNexoSemanticColors.of(context);

    final passwordLen = _password.text.length;
    final lengthOk = passwordLen >= AuthValidators.minPasswordLength &&
        passwordLen <= AuthValidators.maxPasswordLength;
    final matchOk = _confirmPassword.text.isNotEmpty &&
        _confirmPassword.text == _password.text;

    return Scaffold(
      appBar: AppBar(title: const Text('Crear cuenta')),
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
                padding: const EdgeInsets.all(AppSpacing.xl),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: AppSpacing.authMaxWidth,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Align(
                        alignment: Alignment.centerLeft,
                        child: AppIconBadge(
                          icon: Icons.person_add_alt_1_outlined,
                          size: 48,
                          iconSize: 24,
                          useGradient: true,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      Text(
                        'Registra tu cuenta de MedNexo',
                        style: theme.textTheme.headlineSmall,
                      ),
                      const SizedBox(height: AppSpacing.xxs),
                      Text(
                        'Tu cuenta solo gestiona el acceso; las notas clínicas se '
                        'guardan cifradas únicamente en tu dispositivo.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.lg),
                      AppSectionCard(
                        padding: const EdgeInsets.all(AppSpacing.lg),
                        child: Form(
                          key: _formKey,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              TextFormField(
                                controller: _email,
                                keyboardType: TextInputType.emailAddress,
                                autofillHints: const [AutofillHints.email],
                                textInputAction: TextInputAction.next,
                                decoration: const InputDecoration(
                                  labelText: 'Correo',
                                  prefixIcon: Icon(Icons.alternate_email),
                                ),
                                validator: AuthValidators.validateEmail,
                              ),
                              const SizedBox(height: AppSpacing.md),
                              TextFormField(
                                controller: _password,
                                obscureText: _obscurePassword,
                                autofillHints: const [
                                  AutofillHints.newPassword,
                                ],
                                textInputAction: TextInputAction.next,
                                onChanged: (_) => setState(() {}),
                                decoration: InputDecoration(
                                  labelText: 'Contraseña',
                                  prefixIcon: const Icon(Icons.lock_outline),
                                  suffixIcon: IconButton(
                                    tooltip: _obscurePassword
                                        ? 'Mostrar'
                                        : 'Ocultar',
                                    icon: Icon(
                                      _obscurePassword
                                          ? Icons.visibility_off
                                          : Icons.visibility,
                                    ),
                                    onPressed: () => setState(
                                      () =>
                                          _obscurePassword = !_obscurePassword,
                                    ),
                                  ),
                                ),
                                validator: AuthValidators.validatePassword,
                              ),
                              const SizedBox(height: AppSpacing.md),
                              TextFormField(
                                controller: _confirmPassword,
                                obscureText: _obscureConfirm,
                                autofillHints: const [
                                  AutofillHints.newPassword,
                                ],
                                textInputAction: TextInputAction.done,
                                onChanged: (_) => setState(() {}),
                                onFieldSubmitted: (_) => _submit(),
                                decoration: InputDecoration(
                                  labelText: 'Confirmar contraseña',
                                  prefixIcon: const Icon(Icons.lock_outline),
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
                                validator: (value) =>
                                    AuthValidators.validatePasswordConfirmation(
                                  value,
                                  original: _password.text,
                                ),
                              ),
                              const SizedBox(height: AppSpacing.sm),
                              _PasswordRequirementRow(
                                met: lengthOk,
                                label: 'Entre 10 y 128 caracteres',
                                metColor: semantic.success,
                              ),
                              const SizedBox(height: AppSpacing.xxs),
                              _PasswordRequirementRow(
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
                                    ? const SizedBox(
                                        height: 20,
                                        width: 20,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Text('Crear cuenta'),
                              ),
                              const SizedBox(height: AppSpacing.xs),
                              TextButton(
                                onPressed: _busy
                                    ? null
                                    : () => Navigator.of(context).maybePop(),
                                child: const Text('Ya tengo cuenta'),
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
        ],
      ),
    );
  }
}

class _PasswordRequirementRow extends StatelessWidget {
  const _PasswordRequirementRow({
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
    final muted = theme.colorScheme.onSurfaceVariant;
    final color = met ? metColor : muted;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final duration = disableAnimations
        ? Duration.zero
        : const Duration(milliseconds: 180);

    return Row(
      children: [
        AnimatedSwitcher(
          duration: duration,
          child: Icon(
            met ? Icons.check_circle : Icons.radio_button_unchecked,
            key: ValueKey<bool>(met),
            size: 16,
            color: color,
          ),
        ),
        const SizedBox(width: AppSpacing.xs),
        Expanded(
          child: AnimatedDefaultTextStyle(
            duration: duration,
            style: theme.textTheme.bodySmall!.copyWith(
              color: color,
              fontWeight: met ? FontWeight.w600 : FontWeight.w400,
            ),
            child: Text(label),
          ),
        ),
      ],
    );
  }
}
