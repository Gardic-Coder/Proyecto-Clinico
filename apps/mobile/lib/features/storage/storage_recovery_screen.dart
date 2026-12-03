import 'package:flutter/material.dart';

import '../../design_system/design_system.dart';
import '../../storage/local_storage_controller.dart';

/// Pantalla de recuperación controlada ante fallo de descifrado o Keystore
/// (ADR 0005 §2.4.3).
///
/// Garantiza que la aplicación jamás borre ni recree silenciosamente la base
/// de datos clínica cifrada ante un error de clave.
class StorageRecoveryScreen extends StatefulWidget {
  const StorageRecoveryScreen({
    super.key,
    required this.storage,
  });

  final LocalStorageController storage;

  @override
  State<StorageRecoveryScreen> createState() => _StorageRecoveryScreenState();
}

class _StorageRecoveryScreenState extends State<StorageRecoveryScreen> {
  bool _busy = false;

  Future<void> _retryOpen() async {
    setState(() => _busy = true);
    try {
      await widget.storage.initialize();
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _confirmAndReset() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('¿Reiniciar base de datos local?'),
        content: const Text(
          'Esta acción eliminará permanentemente la base de datos cifrada '
          'actual y su clave del dispositivo. Si no tienes un backup (.mnx), '
          'las notas locales no podrán recuperarse.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              foregroundColor: Theme.of(dialogContext).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Eliminar y reiniciar'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.storage.wipeAllLocalData(reinitialize: true);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final detail = widget.storage.errorMessage ??
        'No se pudo descifrar la base de datos clínica local con el Keystore actual.';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Recuperación de datos locales'),
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: AppSpacing.screenPadding,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: AppSectionCard(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 52,
                        height: 52,
                        decoration: BoxDecoration(
                          color: scheme.errorContainer,
                          borderRadius: AppRadius.mdAll,
                          border: Border.all(
                            color: scheme.error.withValues(alpha: 0.25),
                          ),
                        ),
                        child: Icon(
                          Icons.lock_person_outlined,
                          size: 28,
                          color: scheme.onErrorContainer,
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      'No se pudo abrir la base de datos cifrada',
                      style: theme.textTheme.titleLarge,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      detail,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    const AppInlineBanner(
                      tone: AppBannerTone.info,
                      message:
                          'Tus archivos cifrados existentes se han conservado '
                          'sin cambios para evitar pérdida accidental de '
                          'información.',
                    ),
                    const SizedBox(height: AppSpacing.md),
                    FilledButton.icon(
                      onPressed: _busy ? null : _retryOpen,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Reintentar apertura'),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    const OutlinedButton(
                      onPressed: null,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.restore_page_outlined, size: 18),
                          SizedBox(width: AppSpacing.xs),
                          Flexible(
                            child: Text(
                              'Restaurar backup .mnx (próximamente)',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    TextButton.icon(
                      onPressed: _busy ? null : _confirmAndReset,
                      icon: Icon(
                        Icons.delete_forever_outlined,
                        color: scheme.error,
                      ),
                      label: Text(
                        'Reiniciar base local limpia',
                        style: TextStyle(color: scheme.error),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
