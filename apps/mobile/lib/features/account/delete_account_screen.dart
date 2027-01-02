import 'dart:async';

import 'package:flutter/material.dart';

import '../../api/api_client.dart';
import '../../app/state/app_scope.dart';
import '../../design_system/design_system.dart';
import '../auth/auth_validators.dart';

/// Pantalla de eliminación permanente de cuenta con verificación de identidad,
/// opción de borrado de datos locales cifrados y confirmación final explícita.
class DeleteAccountScreen extends StatefulWidget {
  const DeleteAccountScreen({super.key});

  @override
  State<DeleteAccountScreen> createState() => _DeleteAccountScreenState();
}

class _DeleteAccountScreenState extends State<DeleteAccountScreen> {
  final _formKey = GlobalKey<FormState>();
  final _credential = TextEditingController();

  bool _wipeLocalData = true;
  bool _obscure = true;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _credential.dispose();
    super.dispose();
  }

  Future<void> _confirmAndDelete({required bool hasPassword}) async {
    if (!_formKey.currentState!.validate()) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final scheme = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          title: const Text('¿Eliminar cuenta permanentemente?'),
          content: Text(
            _wipeLocalData
                ? 'Se eliminará tu cuenta del servidor, se cerrarán todas tus '
                    'sesiones y se destruirán permanentemente tus notas y base '
                    'de datos local cifrada en este dispositivo.'
                : 'Se eliminará tu cuenta del servidor y se cerrarán todas tus '
                    'sesiones. Tus archivos cifrados locales permanecerán en '
                    'este dispositivo.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: scheme.error,
                foregroundColor: scheme.onError,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Eliminar definitivamente'),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      _busy = true;
      _error = null;
    });

    final session = SessionScope.of(context);
    final navigation = NavigationScope.of(context);
    final storage = StorageScope.maybeOf(context);
    final ragEngine = RagEngineScope.maybeOf(context);
    final activePatient = ActivePatientScope.maybeOf(context);
    final tempCleaner = TempFileCleanerScope.maybeOf(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final navigator = Navigator.of(context);

    try {
      await session.deleteAccount(
        password: hasPassword ? _credential.text : null,
        confirm: hasPassword ? null : _credential.text.trim(),
      );

      if (_wipeLocalData) {
        try {
          await ragEngine?.unload();
        } catch (_) {
          // No bloquea el borrado local si el motor RAG falla al descargarse.
        }
        activePatient?.clear();
        try {
          await storage?.wipeAllLocalData(reinitialize: false);
        } catch (_) {
          // La cuenta ya fue eliminada en el servidor; evita bloquear la salida.
        }
        if (tempCleaner != null) {
          unawaited(() async {
            try {
              await tempCleaner.cleanOnLogout();
            } catch (_) {
              // Limpieza de temporales best-effort.
            }
          }());
        }
      }

      navigation.reset();
      navigator.popUntil((route) => route.isFirst);
      messenger?.showSnackBar(
        const SnackBar(content: Text('Tu cuenta ha sido eliminada.')),
      );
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
    final session = SessionScope.of(context);
    final hasPassword = session.user?.hasPassword ?? true;

    return Scaffold(
      appBar: AppBar(title: const Text('Eliminar cuenta')),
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
                    tone: AppBannerTone.warning,
                    title: 'Acción irreversible',
                    message:
                        'Tu cuenta y todas tus sesiones activas se eliminarán '
                        'del servidor de forma permanente. Esta operación no '
                        'se puede deshacer.',
                  ),
                  const SizedBox(height: AppSpacing.md),
                  AppSectionCard(
                    padding: EdgeInsets.zero,
                    child: CheckboxListTile(
                      value: _wipeLocalData,
                      onChanged: _busy
                          ? null
                          : (value) =>
                              setState(() => _wipeLocalData = value ?? true),
                      controlAffinity: ListTileControlAffinity.leading,
                      title: const Text(
                        'Eliminar también mis notas y datos clínicos cifrados '
                        'de este dispositivo',
                      ),
                      subtitle: const Text(
                        'Borra la base de datos local y su clave del dispositivo.',
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  AppSectionCard(
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    child: Form(
                      key: _formKey,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            hasPassword
                                ? 'Confirma tu identidad con tu contraseña'
                                : 'Confirma escribiendo DELETE',
                            style: theme.textTheme.titleSmall,
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          if (hasPassword)
                            TextFormField(
                              controller: _credential,
                              obscureText: _obscure,
                              autofillHints: const [AutofillHints.password],
                              textInputAction: TextInputAction.done,
                              onFieldSubmitted: (_) => _confirmAndDelete(
                                hasPassword: true,
                              ),
                              decoration: InputDecoration(
                                labelText: 'Contraseña actual',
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
                              validator: AuthValidators.validateCurrentPassword,
                            )
                          else
                            TextFormField(
                              controller: _credential,
                              textCapitalization: TextCapitalization.characters,
                              textInputAction: TextInputAction.done,
                              onFieldSubmitted: (_) => _confirmAndDelete(
                                hasPassword: false,
                              ),
                              decoration: const InputDecoration(
                                labelText: 'Escribe DELETE',
                                hintText: 'DELETE',
                                prefixIcon: Icon(Icons.warning_amber_outlined),
                              ),
                              validator:
                                  AuthValidators.validateDeleteConfirmation,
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
                            onPressed: _busy
                                ? null
                                : () => _confirmAndDelete(
                                      hasPassword: hasPassword,
                                    ),
                            style: FilledButton.styleFrom(
                              backgroundColor: scheme.error,
                              foregroundColor: scheme.onError,
                              minimumSize: const Size.fromHeight(48),
                            ),
                            child: _busy
                                ? SizedBox(
                                    height: 20,
                                    width: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: scheme.onError,
                                    ),
                                  )
                                : const Text('Eliminar mi cuenta'),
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
