import 'package:flutter/material.dart';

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
    final detail = widget.storage.errorMessage ??
        'No se pudo descifrar la base de datos clínica local con el Keystore actual.';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Recuperación de datos locales'),
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Icon(
                    Icons.lock_person_outlined,
                    size: 56,
                    color: theme.colorScheme.error,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'No se pudo abrir la base de datos cifrada',
                    style: theme.textTheme.titleLarge,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    detail,
                    style: theme.textTheme.bodyMedium,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Tus archivos cifrados existentes se han conservado sin cambios '
                    'para evitar pérdida accidental de información.',
                    style: theme.textTheme.bodySmall,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: _busy ? null : _retryOpen,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Reintentar apertura'),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: null,
                    icon: const Icon(Icons.restore_page_outlined),
                    label: const Text('Restaurar backup .mnx (próximamente)'),
                  ),
                  const SizedBox(height: 12),
                  TextButton.icon(
                    onPressed: _busy ? null : _confirmAndReset,
                    icon: Icon(
                      Icons.delete_forever_outlined,
                      color: theme.colorScheme.error,
                    ),
                    label: Text(
                      'Reiniciar base local limpia',
                      style: TextStyle(color: theme.colorScheme.error),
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
