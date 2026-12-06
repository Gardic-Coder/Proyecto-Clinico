import 'package:flutter/material.dart';

import '../../api/api_client.dart';
import '../../app/router/app_routes.dart';
import '../../app/state/app_scope.dart';
import '../../app/state/session.dart';
import '../../config.dart';
import '../../design_system/design_system.dart';
import 'auth_validators.dart';
import 'google_auth_client.dart';
import 'password_recovery_screen.dart';
import 'register_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({
    super.key,
    this.externalAuthSlot,
    this.allowServerOverride = AppConfig.allowServerOverride,
  });

  /// Punto de extensión para proveedores externos (ej. botón "Continuar con
  /// Google" en #54) sin duplicar la pantalla de acceso.
  final Widget? externalAuthSlot;

  /// Muestra el botón inferior para cambiar la URL del servidor. Oculto por
  /// defecto en beta cerrada y producción (#103).
  final bool allowServerOverride;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();

  bool _busy = false;
  bool _obscure = true;
  bool _googleEnabled = false;
  String? _loadedProvidersForUrl;
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final session = SessionScope.of(context);
    if (_loadedProvidersForUrl != session.serverUrl) {
      _loadedProvidersForUrl = session.serverUrl;
      _loadAuthProviders(session);
    }
  }

  Future<void> _loadAuthProviders(Session session) async {
    if (!session.isGoogleSignInConfigured) {
      if (_googleEnabled && mounted) {
        setState(() => _googleEnabled = false);
      }
      return;
    }
    try {
      final providers = await session.fetchAuthProviders();
      if (!mounted) return;
      setState(() => _googleEnabled = providers.google);
    } catch (_) {
      if (!mounted) return;
      setState(() => _googleEnabled = false);
    }
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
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
      await session.login(_email.text, _password.text);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = AuthValidators.friendlyError(e));
    } catch (e) {
      if (mounted) setState(() => _error = 'Error inesperado: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submitGoogle() async {
    setState(() {
      _busy = true;
      _error = null;
    });

    final session = SessionScope.of(context);
    try {
      await session.loginWithGoogle();
    } on GoogleAuthCancelledException {
      // Cancelación voluntaria del selector de cuenta: no muestra error.
    } on GoogleAuthException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = AuthValidators.friendlyError(e));
    } catch (e) {
      if (mounted) setState(() => _error = 'Error inesperado: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openRegister() {
    final navigator = Navigator.of(context);
    try {
      navigator.pushNamed(AppRoutes.register);
    } catch (_) {
      navigator.push(
        MaterialPageRoute<void>(builder: (_) => const RegisterScreen()),
      );
    }
  }

  void _openPasswordRecovery() {
    final navigator = Navigator.of(context);
    final email = _email.text.trim();
    try {
      navigator.pushNamed(
        AppRoutes.passwordRecovery,
        arguments: email.isEmpty ? null : email,
      );
    } catch (_) {
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => PasswordRecoveryScreen(initialEmail: email),
        ),
      );
    }
  }

  Future<void> _openServerDialog() async {
    final session = SessionScope.of(context);
    final controller = TextEditingController(text: session.serverUrl);
    String? statusMsg;
    bool statusOk = false;
    bool testing = false;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            Future<void> testConnection() async {
              setDialogState(() {
                testing = true;
                statusMsg = null;
              });
              ApiClient? probe;
              try {
                probe = ApiClient(
                  baseUrl: ApiClient.normalizeBaseUrl(controller.text),
                );
                await probe.healthCheck();
                setDialogState(() {
                  statusOk = true;
                  statusMsg = 'Conexión exitosa';
                });
              } on FormatException {
                setDialogState(() {
                  statusOk = false;
                  statusMsg =
                      'URL no permitida: usa https o un host local en debug';
                });
              } on ApiException catch (e) {
                setDialogState(() {
                  statusOk = false;
                  statusMsg = e.message;
                });
              } catch (e) {
                setDialogState(() {
                  statusOk = false;
                  statusMsg = 'Error: $e';
                });
              } finally {
                probe?.close();
                setDialogState(() => testing = false);
              }
            }

            return AlertDialog(
              title: const Text('Configurar servidor'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: controller,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                      labelText: 'URL de la API',
                      hintText: 'http://10.0.2.2:8080',
                      helperText: 'Emulador: 10.0.2.2 · Dispositivo: adb reverse',
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  OutlinedButton.icon(
                    onPressed: testing ? null : testConnection,
                    icon: testing
                        ? const SizedBox(
                            height: 16,
                            width: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.wifi_tethering),
                    label: const Text('Probar conexión'),
                  ),
                  if (statusMsg != null) ...[
                    const SizedBox(height: AppSpacing.sm),
                    AppInlineBanner(
                      message: statusMsg!,
                      tone: statusOk
                          ? AppBannerTone.success
                          : AppBannerTone.error,
                    ),
                  ],
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Cancelar'),
                ),
                FilledButton(
                  onPressed: () async {
                    try {
                      await session.updateServerUrl(controller.text);
                    } on FormatException {
                      setDialogState(() {
                        statusOk = false;
                        statusMsg =
                            'URL no permitida: usa https o un host local en debug';
                      });
                      return;
                    }
                    _loadedProvidersForUrl = session.serverUrl;
                    await _loadAuthProviders(session);
                    if (dialogContext.mounted) {
                      Navigator.of(dialogContext).pop();
                    }
                  },
                  child: const Text('Guardar'),
                ),
              ],
            );
          },
        );
      },
    );
    controller.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final semantic = MedNexoSemanticColors.of(context);
    final session = SessionScope.of(context);

    final effectiveAuthSlot = widget.externalAuthSlot ??
        (_googleEnabled
            ? OutlinedButton.icon(
                onPressed: _busy ? null : _submitGoogle,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                icon: const Icon(Icons.account_circle_outlined),
                label: const Text('Continuar con Google'),
              )
            : null);

    return Scaffold(
      body: Stack(
        children: [
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 250,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      scheme.primaryContainer.withValues(
                        alpha: isDark ? 0.20 : 0.48,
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
                      Center(
                        child: Container(
                          width: 78,
                          height: 78,
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: scheme.primaryContainer.withValues(
                              alpha: isDark ? 0.35 : 0.65,
                            ),
                            borderRadius: BorderRadius.circular(24),
                          ),
                          child: Container(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  scheme.primary,
                                  scheme.primary.withValues(alpha: 0.85),
                                ],
                              ),
                              borderRadius: BorderRadius.circular(17),
                              boxShadow: isDark
                                  ? null
                                  : [
                                      BoxShadow(
                                        color: scheme.primary
                                            .withValues(alpha: 0.25),
                                        blurRadius: 12,
                                        offset: const Offset(0, 4),
                                      ),
                                    ],
                            ),
                            child: Icon(
                              Icons.health_and_safety_outlined,
                              size: 32,
                              color: scheme.onPrimary,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      Text(
                        'MedNexo',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.headlineMedium,
                      ),
                      const SizedBox(height: AppSpacing.xxs),
                      Text(
                        'Asistente clínico',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm,
                            vertical: AppSpacing.xxs + 1,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.surface,
                            borderRadius: AppRadius.pillAll,
                            border: Border.all(color: semantic.borderSubtle),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.lock_outline,
                                size: 13,
                                color: scheme.primary,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                'Local-first · Cifrado en este dispositivo',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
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
                                obscureText: _obscure,
                                autofillHints: const [AutofillHints.password],
                                textInputAction: TextInputAction.done,
                                onFieldSubmitted: (_) => _submit(),
                                decoration: InputDecoration(
                                  labelText: 'Contraseña',
                                  prefixIcon: const Icon(Icons.lock_outline),
                                  suffixIcon: IconButton(
                                    tooltip: _obscure ? 'Mostrar' : 'Ocultar',
                                    icon: Icon(
                                      _obscure
                                          ? Icons.visibility_off
                                          : Icons.visibility,
                                    ),
                                    onPressed: () =>
                                        setState(() => _obscure = !_obscure),
                                  ),
                                ),
                                validator: AuthValidators.validatePassword,
                              ),
                              Align(
                                alignment: Alignment.centerRight,
                                child: TextButton(
                                  onPressed:
                                      _busy ? null : _openPasswordRecovery,
                                  child:
                                      const Text('¿Olvidaste tu contraseña?'),
                                ),
                              ),
                              if (_error != null) ...[
                                const SizedBox(height: AppSpacing.xs),
                                AppInlineBanner(
                                  message: _error!,
                                  tone: AppBannerTone.error,
                                ),
                              ],
                              const SizedBox(height: AppSpacing.sm),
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
                                    : const Text('Entrar'),
                              ),
                              if (effectiveAuthSlot != null) ...[
                                const SizedBox(height: AppSpacing.md),
                                Row(
                                  children: [
                                    const Expanded(child: Divider()),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: AppSpacing.sm,
                                      ),
                                      child: Text(
                                        'o',
                                        style: theme.textTheme.bodySmall,
                                      ),
                                    ),
                                    const Expanded(child: Divider()),
                                  ],
                                ),
                                const SizedBox(height: AppSpacing.md),
                                effectiveAuthSlot,
                              ],
                              const SizedBox(height: AppSpacing.xs),
                              TextButton(
                                onPressed: _busy ? null : _openRegister,
                                child: const Text('Crear una cuenta nueva'),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (widget.allowServerOverride) ...[
                        const SizedBox(height: AppSpacing.md),
                        TextButton.icon(
                          onPressed: _busy ? null : _openServerDialog,
                          icon: const Icon(Icons.dns_outlined, size: 18),
                          label: Text(
                            'Servidor: ${session.serverUrl}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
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
