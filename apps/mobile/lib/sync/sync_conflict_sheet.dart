import 'package:flutter/material.dart';

import '../design_system/design_system.dart';
import 'zk_sync_engine.dart';
import 'zk_sync_models.dart';

/// Fila de estado de sincronización ZK visible en Ajustes (#254).
class SyncStatusTile extends StatelessWidget {
  const SyncStatusTile({
    super.key,
    required this.engine,
    this.onTapSync,
    this.onOpenConflicts,
  });

  final ZkSyncEngine engine;
  final VoidCallback? onTapSync;
  final VoidCallback? onOpenConflicts;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: engine,
      builder: (context, _) {
        final (label, tone, icon) = switch (engine.status) {
          ZkSyncStatus.disabled => (
              'Desactivada',
              AppStatusTone.neutral,
              Icons.cloud_off_outlined,
            ),
          ZkSyncStatus.idle => (
              engine.isMandatory ? 'Nube ZK obligatoria' : 'Sincronizado',
              AppStatusTone.success,
              Icons.cloud_done_outlined,
            ),
          ZkSyncStatus.syncing => (
              'Sincronizando...',
              AppStatusTone.info,
              Icons.sync,
            ),
          ZkSyncStatus.conflictPending => (
              '${engine.pendingConflicts.length} conflicto(s)',
              AppStatusTone.warning,
              Icons.warning_amber_rounded,
            ),
          ZkSyncStatus.error => (
              'Reintento pendiente',
              AppStatusTone.danger,
              Icons.error_outline,
            ),
        };

        final subtitle = engine.pendingConflicts.isNotEmpty
            ? 'Toca para revisar y resolver conflictos sin perder datos.'
            : engine.pendingOutbox.isNotEmpty
                ? '${engine.pendingOutbox.length} cambio(s) cifrado(s) en cola.'
                : engine.isMandatory
                    ? 'PWA: la nube cifrada ZK es obligatoria.'
                    : 'Sincronización cifrada de extremo a extremo (opt-in).';

        return AppSectionTile(
          key: const ValueKey('settings_sync_status_tile'),
          title: 'Sincronización cifrada',
          subtitle: subtitle,
          icon: icon,
          badge: AppStatusChip(label: label, icon: icon, tone: tone),
          onTap: engine.pendingConflicts.isNotEmpty
              ? onOpenConflicts
              : onTapSync,
        );
      },
    );
  }
}

/// Hoja modal para que el clínico resuelva un [SyncConflict] eligiendo
/// conservar la copia local, la versión en la nube o ambas (#254).
Future<SyncConflictResolution?> showSyncConflictSheet(
  BuildContext context, {
  required SyncConflict conflict,
}) {
  final subtitle = conflict.isRemoteTombstone
      ? 'Este registro fue eliminado en otro dispositivo mientras lo editabas.'
      : 'Se detectaron cambios simultáneos en dos dispositivos (v${conflict.localVersion} vs v${conflict.remoteVersion}).';

  return showAppActionSheet<SyncConflictResolution>(
    context,
    title: 'Resolver conflicto de sincronización',
    subtitle: subtitle,
    actions: const [
      AppSheetAction(
        key: ValueKey('sync_conflict_keep_both'),
        value: SyncConflictResolution.keepBoth,
        label: 'Conservar ambos',
        subtitle: 'Mantiene la versión remota y guarda tu edición como copia.',
        icon: Icons.file_copy_outlined,
      ),
      AppSheetAction(
        key: ValueKey('sync_conflict_keep_local'),
        value: SyncConflictResolution.keepLocal,
        label: 'Conservar mi versión local',
        subtitle: 'Sobrescribe la nube con tus cambios de este dispositivo.',
        icon: Icons.smartphone_outlined,
      ),
      AppSheetAction(
        key: ValueKey('sync_conflict_keep_remote'),
        value: SyncConflictResolution.keepRemote,
        label: 'Conservar versión de la nube',
        subtitle: 'Aplica el estado remoto más reciente.',
        icon: Icons.cloud_download_outlined,
      ),
    ],
  );
}
