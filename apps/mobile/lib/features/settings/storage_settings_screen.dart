import 'package:flutter/material.dart';

import '../../app/state/app_scope.dart';
import '../../design_system/design_system.dart';
import '../../platform/storage/clinical_storage.dart';

/// Pantalla de uso de almacenamiento local, limpieza de caché y borrado
/// seguro (*crypto-shredding*) de los datos clínicos del dispositivo.
class StorageSettingsScreen extends StatefulWidget {
  const StorageSettingsScreen({
    super.key,
    this.usageService,
    this.onExportBackup,
    this.onRestoreBackup,
  });

  final StorageUsage? usageService;

  /// Callbacks opcionales de respaldo cifrado `.mnx` (#39), inyectados en
  /// plataformas nativas (en PWA se utiliza sincronización ZK en la nube).
  final Future<String?> Function(String passphrase)? onExportBackup;
  final Future<String?> Function(String passphrase)? onRestoreBackup;

  @override
  State<StorageSettingsScreen> createState() => _StorageSettingsScreenState();
}

class _StorageSettingsScreenState extends State<StorageSettingsScreen> {
  StorageUsageSnapshot? _snapshot;
  bool _loading = true;
  bool _busyAction = false;
  String? _error;

  StorageUsage? _resolveService(BuildContext context) {
    return widget.usageService ?? StorageUsageScope.maybeOf(context);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loading && _snapshot == null && _error == null) {
      _refresh();
    }
  }

  Future<void> _refresh() async {
    final service = _resolveService(context);
    if (service == null) {
      setState(() {
        _error = 'El almacenamiento local no está disponible en esta plataforma.';
        _loading = false;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final snapshot = await service.inspect();
      if (!mounted) return;
      setState(() {
        _snapshot = snapshot;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'No se pudo medir el almacenamiento local: $e';
        _loading = false;
      });
    }
  }

  Future<void> _clearCache() async {
    final service = _resolveService(context);
    if (service == null) return;
    setState(() => _busyAction = true);
    try {
      final freed = await service.clearTemporaryCache();
      await _refresh();
      if (!mounted) return;
      final label = freed > 0
          ? 'Caché temporal liberada (${formatStorageBytes(freed)}).'
          : 'No había archivos temporales por limpiar.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(label)),
      );
    } finally {
      if (mounted) {
        setState(() => _busyAction = false);
      }
    }
  }

  Future<void> _promptBackupPassphrase({required bool isRestore}) async {
    final callback =
        isRestore ? widget.onRestoreBackup : widget.onExportBackup;
    if (callback == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'El respaldo local .mnx solo aplica en nativo; en PWA usa sincronización cifrada en la nube.',
          ),
        ),
      );
      return;
    }

    final passphrase = await showDialog<String>(
      context: context,
      builder: (_) => _BackupPassphraseDialog(isRestore: isRestore),
    );
    if (passphrase == null || passphrase.isEmpty || !mounted) return;

    setState(() => _busyAction = true);
    try {
      final resultMessage = await callback(passphrase);
      await _refresh();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            resultMessage ??
                (isRestore
                    ? 'Backup cifrado (.mnx) restaurado correctamente.'
                    : 'Backup cifrado (.mnx) exportado correctamente.'),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error en respaldo .mnx: $e')),
      );
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  Future<void> _confirmAndWipeLocalData() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => const _WipeConfirmationDialog(),
    );
    if (confirmed != true || !mounted) return;

    final storage = StorageScope.maybeOf(context);
    if (storage == null) return;
    final ragEngine = RagEngineScope.maybeOf(context);
    final dlcManager = DlcScope.maybeOf(context);
    final activePatient = ActivePatientScope.maybeOf(context);
    final tempCleaner = TempFileCleanerScope.maybeOf(context);

    setState(() => _busyAction = true);
    try {
      await ragEngine?.unload();
      activePatient?.clear();
      await storage.wipeAllLocalData(reinitialize: true);
      await tempCleaner?.cleanOnLogout();
      await dlcManager?.initialize();
      await _refresh();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Datos clínicos, modelos, temporales y claves locales eliminados.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo completar el borrado local: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _busyAction = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final storage = StorageScope.maybeOf(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Almacenamiento local'),
        actions: [
          IconButton(
            tooltip: 'Actualizar',
            onPressed: (_loading || _busyAction) ? null : _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _buildBody(context, storage != null),
    );
  }

  Widget _buildBody(BuildContext context, bool hasStorageController) {
    if (_loading && _snapshot == null) {
      return const AppLoadingState(
        useSkeleton: true,
        skeletonItemCount: 3,
      );
    }

    if (_error != null && _snapshot == null) {
      return AppErrorState(
        title: 'No se pudo leer el almacenamiento',
        message: _error!,
        onRetry: _refresh,
      );
    }

    final snapshot = _snapshot!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final semantic = MedNexoSemanticColors.of(context);

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: AppSpacing.contentMaxWidth,
        ),
        child: ListView(
          padding: AppSpacing.screenPadding,
          children: [
            AppSectionCard(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer,
                      borderRadius: AppRadius.mdAll,
                    ),
                    child: Icon(
                      Icons.storage_outlined,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Espacio total utilizado',
                          style: theme.textTheme.bodySmall,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          formatStorageBytes(snapshot.totalBytes),
                          style: AppTypography.tabular(
                            theme.textTheme.headlineSmall!,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                      vertical: AppSpacing.xxs + 1,
                    ),
                    decoration: BoxDecoration(
                      color: semantic.successContainer,
                      borderRadius: AppRadius.pillAll,
                    ),
                    child: Text(
                      snapshot.isDatabaseEncrypted
                          ? 'SQLCipher v4'
                          : 'Sin BD aún',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: semantic.onSuccessContainer,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.sectionGap),
            const AppSectionHeader(title: 'Desglose en dispositivo'),
            AppSectionCard(
              padding: EdgeInsets.zero,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _MetricTile(
                    icon: Icons.lock_outline,
                    title: 'Base de datos cifrada',
                    subtitle: 'Notas, plantillas y calculadoras',
                    value: formatStorageBytes(snapshot.databaseBytes),
                  ),
                  const Divider(),
                  _MetricTile(
                    icon: Icons.cleaning_services_outlined,
                    title: 'Caché temporal',
                    subtitle: 'Archivos temporales de captura y vista previa',
                    value: formatStorageBytes(snapshot.cacheBytes),
                  ),
                  if (snapshot.modelsBytes > 0) ...[
                    const Divider(),
                    _MetricTile(
                      icon: Icons.memory_outlined,
                      title: 'Modelos locales de voz',
                      subtitle: 'Descargados para transcripción offline',
                      value: formatStorageBytes(snapshot.modelsBytes),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.sectionGap),
            const AppSectionHeader(title: 'Registros almacenados'),
            AppSectionCard(
              padding: EdgeInsets.zero,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _MetricTile(
                    icon: Icons.description_outlined,
                    title: 'Notas clínicas locales',
                    value: '${snapshot.activeNotesCount}',
                  ),
                  const Divider(),
                  _MetricTile(
                    icon: Icons.view_list_outlined,
                    title: 'Plantillas personalizadas',
                    value: '${snapshot.customTemplatesCount}',
                  ),
                  const Divider(),
                  _MetricTile(
                    icon: Icons.calculate_outlined,
                    title: 'Calculadoras personalizadas',
                    value: '${snapshot.customCalculatorsCount}',
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.sectionGap),
            const AppSectionHeader(title: 'Respaldo cifrado (.mnx)'),
            AppSectionCard(
              padding: EdgeInsets.zero,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    key: const ValueKey('storage_export_mnx_tile'),
                    enabled: !_busyAction,
                    leading: const Icon(Icons.file_upload_outlined),
                    title: const Text('Exportar backup cifrado (.mnx)'),
                    subtitle: const Text(
                      'Cifra pacientes, notas, fragmentos y plantillas v2 con Argon2id + AES-256-GCM (sin vectores ni frase de recuperación).',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _promptBackupPassphrase(isRestore: false),
                  ),
                  const Divider(),
                  ListTile(
                    key: const ValueKey('storage_restore_mnx_tile'),
                    enabled: !_busyAction,
                    leading: const Icon(Icons.restore_page_outlined),
                    title: const Text('Restaurar backup cifrado (.mnx)'),
                    subtitle: const Text(
                      'Valida integridad, versión y migra backups v1 a v2.',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _promptBackupPassphrase(isRestore: true),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.sectionGap),
            const AppSectionHeader(title: 'Mantenimiento'),
            AppSectionCard(
              padding: EdgeInsets.zero,
              child: ListTile(
                enabled: !_busyAction,
                leading: const Icon(Icons.delete_sweep_outlined),
                title: const Text('Limpiar caché temporal'),
                subtitle: const Text(
                  'Libera archivos temporales sin tocar tus notas ni claves.',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: _clearCache,
              ),
            ),
            if (hasStorageController) ...[
              const SizedBox(height: AppSpacing.sectionGap),
              const AppSectionHeader(title: 'Zona de peligro'),
              AppSectionCard(
                padding: EdgeInsets.zero,
                child: ListTile(
                  enabled: !_busyAction,
                  leading: Icon(
                    Icons.delete_forever_outlined,
                    color: scheme.error,
                  ),
                  title: Text(
                    'Borrar todos los datos locales',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.error,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: const Text(
                    'Elimina notas, pacientes, modelos ONNX/RAG/CIE-10, '
                    'temporales y destruye las claves de cifrado.',
                  ),
                  trailing: Icon(Icons.chevron_right, color: scheme.error),
                  onTap: _confirmAndWipeLocalData,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _BackupPassphraseDialog extends StatefulWidget {
  const _BackupPassphraseDialog({required this.isRestore});

  final bool isRestore;

  @override
  State<_BackupPassphraseDialog> createState() =>
      _BackupPassphraseDialogState();
}

class _BackupPassphraseDialogState extends State<_BackupPassphraseDialog> {
  final _controller = TextEditingController();
  bool _obscure = true;
  bool _valid = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        widget.isRestore
            ? 'Contraseña del backup .mnx'
            : 'Proteger backup .mnx',
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.isRestore
                ? 'Introduce la contraseña con la que cifraste el archivo .mnx.'
                : 'Elige una contraseña (mínimo 8 caracteres). La frase de recuperación nunca se incluye en el backup.',
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _controller,
            obscureText: _obscure,
            autofocus: true,
            decoration: InputDecoration(
              labelText: 'Contraseña del backup',
              suffixIcon: IconButton(
                onPressed: () => setState(() => _obscure = !_obscure),
                icon: Icon(
                  _obscure ? Icons.visibility_off : Icons.visibility,
                ),
              ),
            ),
            onChanged: (value) {
              final ok = value.length >= 8;
              if (ok != _valid) setState(() => _valid = ok);
            },
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _valid
              ? () => Navigator.of(context).pop(_controller.text)
              : null,
          child: Text(widget.isRestore ? 'Restaurar' : 'Exportar'),
        ),
      ],
    );
  }
}

class _WipeConfirmationDialog extends StatefulWidget {
  const _WipeConfirmationDialog();

  @override
  State<_WipeConfirmationDialog> createState() =>
      _WipeConfirmationDialogState();
}

class _WipeConfirmationDialogState extends State<_WipeConfirmationDialog> {
  final _controller = TextEditingController();
  bool _canConfirm = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('¿Borrar todos los datos locales?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Esta acción eliminará permanentemente todas las notas clínicas, '
            'pacientes, plantillas y calculadoras personalizadas, modelos '
            'ONNX/RAG/CIE-10, documentos importados, archivos temporales, '
            'licencias locales y claves de cifrado del dispositivo. Tu cuenta '
            'seguirá activa.',
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _controller,
            textCapitalization: TextCapitalization.characters,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Escribe BORRAR para confirmar',
              hintText: 'BORRAR',
            ),
            onChanged: (value) {
              final matches = value.trim() == 'BORRAR';
              if (matches != _canConfirm) {
                setState(() => _canConfirm = matches);
              }
            },
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: scheme.error,
            foregroundColor: scheme.onError,
          ),
          onPressed:
              _canConfirm ? () => Navigator.of(context).pop(true) : null,
          child: const Text('Eliminar datos locales'),
        ),
      ],
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
    required this.icon,
    required this.title,
    required this.value,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String value;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      dense: true,
      leading: Icon(icon),
      title: Text(title),
      subtitle: subtitle != null ? Text(subtitle!) : null,
      trailing: Text(
        value,
        style: AppTypography.tabular(
          theme.textTheme.titleSmall!,
        ),
      ),
    );
  }
}
