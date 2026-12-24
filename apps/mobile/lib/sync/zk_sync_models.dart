/// Modelos de sincronización cifrada ZK (#254).
///
/// Ninguna estructura de cola (`EncryptedOutboxEntry`) ni representación
/// `toString()` expone contenido clínico en claro.
library;

import '../security/zk_entity_cipher.dart';
import '../security/zk_entity_type.dart';

/// Estado observable del motor de sincronización.
enum ZkSyncStatus {
  disabled,
  idle,
  syncing,
  conflictPending,
  error,
}

/// Estrategias de resolución de conflictos en cliente.
enum SyncConflictResolution {
  keepLocal,
  keepRemote,
  keepBoth,
}

/// Entrada cifrada en la cola de salida (outbox).
///
/// Contiene exclusivamente el [EncryptedEntity] ya cifrado y metadatos de
/// reintento/versión: cero texto clínico en claro.
class EncryptedOutboxEntry {
  const EncryptedOutboxEntry({
    required this.blob,
    required this.baseVersion,
    required this.queuedAt,
    this.attemptCount = 0,
    this.nextRetryAt,
  });

  final EncryptedEntity blob;
  final int baseVersion;
  final DateTime queuedAt;
  final int attemptCount;
  final DateTime? nextRetryAt;

  String get entityKey => '${blob.entityType.wireName}:${blob.entityId}';

  EncryptedOutboxEntry copyWith({
    EncryptedEntity? blob,
    int? baseVersion,
    int? attemptCount,
    DateTime? nextRetryAt,
  }) {
    return EncryptedOutboxEntry(
      blob: blob ?? this.blob,
      baseVersion: baseVersion ?? this.baseVersion,
      queuedAt: queuedAt,
      attemptCount: attemptCount ?? this.attemptCount,
      nextRetryAt: nextRetryAt ?? this.nextRetryAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'blob': blob.toJson(),
        'base_version': baseVersion,
        'queued_at': queuedAt.toUtc().toIso8601String(),
        'attempt_count': attemptCount,
        if (nextRetryAt != null)
          'next_retry_at': nextRetryAt!.toUtc().toIso8601String(),
      };

  @override
  String toString() =>
      'EncryptedOutboxEntry(key: $entityKey, baseVersion: $baseVersion, '
      'version: ${blob.version}, attempts: $attemptCount)';
}

/// Página de pull incremental por cursor desde la nube ZK.
class SyncPullPage {
  const SyncPullPage({
    required this.blobs,
    required this.nextCursor,
    required this.hasMore,
  });

  final List<EncryptedEntity> blobs;
  final String? nextCursor;
  final bool hasMore;
}

/// Resultado de un push optimista (`base_version`).
class SyncPushResult {
  const SyncPushResult._({
    required this.accepted,
    this.acceptedVersion,
    this.conflictRemoteBlob,
  });

  const SyncPushResult.accepted(int version)
      : this._(accepted: true, acceptedVersion: version);

  const SyncPushResult.conflict(EncryptedEntity remoteBlob)
      : this._(accepted: false, conflictRemoteBlob: remoteBlob);

  final bool accepted;
  final int? acceptedVersion;
  final EncryptedEntity? conflictRemoteBlob;
}

/// Conflicto de sincronización descifrado únicamente en RAM para resolución
/// explícita por el clínico en la UI.
class SyncConflict {
  const SyncConflict({
    required this.entityType,
    required this.entityId,
    required this.localPayload,
    required this.remotePayload,
    required this.localVersion,
    required this.remoteVersion,
    required this.localUpdatedAt,
    required this.remoteUpdatedAt,
    required this.isRemoteTombstone,
  });

  final ZkEntityType entityType;
  final String entityId;
  final Map<String, dynamic> localPayload;
  final Map<String, dynamic> remotePayload;
  final int localVersion;
  final int remoteVersion;
  final DateTime localUpdatedAt;
  final DateTime remoteUpdatedAt;
  final bool isRemoteTombstone;

  String get entityKey => '${entityType.wireName}:$entityId';

  @override
  String toString() =>
      'SyncConflict(key: $entityKey, localV: $localVersion, '
      'remoteV: $remoteVersion, tombstone: $isRemoteTombstone)';
}

/// Registro genérico de entrada para migración one-time de datos locales v2.
class LocalV2MigrationItem {
  const LocalV2MigrationItem({
    required this.entityType,
    required this.entityId,
    required this.payload,
    this.updatedAt,
    this.deletedAt,
  });

  final ZkEntityType entityType;
  final String entityId;
  final Map<String, dynamic> payload;
  final DateTime? updatedAt;
  final DateTime? deletedAt;

  String get entityKey => '${entityType.wireName}:$entityId';
}

/// Reporte del proceso de migración one-time (reanudable).
class V2MigrationReport {
  const V2MigrationReport({
    required this.migratedCount,
    required this.skippedAlreadyMigrated,
    required this.totalItems,
    required this.completed,
  });

  final int migratedCount;
  final int skippedAlreadyMigrated;
  final int totalItems;
  final bool completed;
}

/// Resumen de un ciclo de sincronización (`syncNow`).
class SyncCycleReport {
  const SyncCycleReport({
    required this.pushedCount,
    required this.pulledCount,
    required this.autoMergedCount,
    required this.conflictsCount,
    required this.deferredRetryCount,
  });

  final int pushedCount;
  final int pulledCount;
  final int autoMergedCount;
  final int conflictsCount;
  final int deferredRetryCount;
}
