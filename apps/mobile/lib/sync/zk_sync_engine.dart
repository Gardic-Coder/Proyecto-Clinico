/// Motor de sincronización cifrada ZK y migración v2 (#254).
///
/// Características principales:
/// - Outbox local estrictamente cifrado (`EncryptedEntity`, cero texto plano).
/// - Pull incremental por cursor con reanudación idempotente.
/// - Concurrencia optimista (`base_version` / 409 Conflict).
/// - Resolución de conflictos en cliente:
///   - Merge automático campo a campo cuando dos ediciones de nota tocan
///     claves disjuntas en `values`/`fields`.
///   - Conflicto explícito y opción "conservar ambos" cuando hay colisión en
///     texto o en `NoteFragment`.
///   - Detección de tombstone remoto vs edición local con aviso claro.
/// - Reintentos con backoff exponencial acotado.
/// - Migración one-time reanudable de datos locales v2 sin duplicar entidades.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../security/zk_entity_cipher.dart';
import '../security/zk_entity_type.dart';
import 'zk_sync_models.dart';

/// Transporte remoto de blobs cifrados ZK (implementado contra `/v1/sync/*` o
/// en memoria para pruebas).
abstract interface class ZkSyncTransport {
  Future<SyncPushResult> pushBlob({
    required String userId,
    required EncryptedEntity blob,
    required int baseVersion,
  });

  Future<SyncPullPage> pullBlobs({
    required String userId,
    String? cursor,
    int limit = 50,
  });
}

/// Almacén local descifrado en cliente con el que converge [ZkSyncEngine].
class SyncLocalEntityRecord {
  const SyncLocalEntityRecord({
    required this.entityType,
    required this.entityId,
    required this.version,
    required this.payload,
    required this.updatedAt,
    this.deletedAt,
  });

  final ZkEntityType entityType;
  final String entityId;
  final int version;
  final Map<String, dynamic> payload;
  final DateTime updatedAt;
  final DateTime? deletedAt;

  String get entityKey => '${entityType.wireName}:$entityId';
}

/// Servidor ZK en memoria multi-usuario para pruebas de convergencia,
/// conflictos, reanudación tras fallos y aislamiento IDOR entre usuarios.
class InMemoryZkSyncCloudServer implements ZkSyncTransport {
  final Map<String, List<_CloudEvent>> _userLog = <String, List<_CloudEvent>>{};
  final Map<String, Map<String, EncryptedEntity>> _userLatest =
      <String, Map<String, EncryptedEntity>>{};

  /// Si es > 0, las próximas `failNextRequests` llamadas lanzan error de red.
  int failNextRequests = 0;

  Map<String, EncryptedEntity> latestForUser(String userId) =>
      Map<String, EncryptedEntity>.unmodifiable(_userLatest[userId] ?? const {});

  @override
  Future<SyncPushResult> pushBlob({
    required String userId,
    required EncryptedEntity blob,
    required int baseVersion,
  }) async {
    if (failNextRequests > 0) {
      failNextRequests--;
      throw StateError('Simulated transient network failure');
    }

    final latestMap =
        _userLatest.putIfAbsent(userId, () => <String, EncryptedEntity>{});
    final key = '${blob.entityType.wireName}:${blob.entityId}';
    final existing = latestMap[key];
    final currentVersion = existing?.version ?? 0;

    if (currentVersion != baseVersion) {
      return SyncPushResult.conflict(existing!);
    }

    latestMap[key] = blob;
    final log = _userLog.putIfAbsent(userId, () => <_CloudEvent>[]);
    log.add(_CloudEvent(seq: log.length + 1, blob: blob));
    return SyncPushResult.accepted(blob.version);
  }

  @override
  Future<SyncPullPage> pullBlobs({
    required String userId,
    String? cursor,
    int limit = 50,
  }) async {
    if (failNextRequests > 0) {
      failNextRequests--;
      throw StateError('Simulated transient network failure');
    }

    final log = _userLog[userId] ?? const <_CloudEvent>[];
    final startSeq = int.tryParse(cursor ?? '0') ?? 0;
    final remaining = log.where((e) => e.seq > startSeq).toList();
    final pageItems = remaining.take(limit).toList();
    final nextCursor = pageItems.isEmpty
        ? (cursor ?? '0')
        : pageItems.last.seq.toString();

    return SyncPullPage(
      blobs: pageItems.map((e) => e.blob).toList(growable: false),
      nextCursor: nextCursor,
      hasMore: remaining.length > limit,
    );
  }
}

class _CloudEvent {
  const _CloudEvent({required this.seq, required this.blob});
  final int seq;
  final EncryptedEntity blob;
}

/// Motor de sincronización cifrada ZK multi-plataforma (#254).
class ZkSyncEngine extends ChangeNotifier {
  ZkSyncEngine({
    required this.userId,
    required this.cipher,
    required this.transport,
    this.isMandatory = false,
    bool initialEnabled = true,
    this.baseBackoff = const Duration(seconds: 2),
    this.maxBackoff = const Duration(minutes: 5),
    DateTime Function()? clock,
  })  : _enabled = isMandatory ? true : initialEnabled,
        _clock = clock ?? (() => DateTime.now().toUtc());

  final String userId;
  final ZkEntityCipher cipher;
  final ZkSyncTransport transport;

  /// `true` en PWA (sync obligatorio); `false` en Android/iOS (opt-in).
  final bool isMandatory;
  final Duration baseBackoff;
  final Duration maxBackoff;
  final DateTime Function() _clock;

  bool _enabled;
  ZkSyncStatus _status = ZkSyncStatus.idle;
  String? _pullCursor;
  DateTime? _lastSyncAt;
  String? _lastError;

  final Map<String, SyncLocalEntityRecord> _localStore =
      <String, SyncLocalEntityRecord>{};
  final Map<String, EncryptedOutboxEntry> _outbox =
      <String, EncryptedOutboxEntry>{};
  final Map<String, SyncConflict> _conflicts = <String, SyncConflict>{};
  final Set<String> _migratedKeys = <String>{};

  bool get isEnabled => isMandatory || _enabled;
  ZkSyncStatus get status =>
      !isEnabled ? ZkSyncStatus.disabled : _status;
  String? get pullCursor => _pullCursor;
  DateTime? get lastSyncAt => _lastSyncAt;
  String? get lastError => _lastError;

  List<EncryptedOutboxEntry> get pendingOutbox =>
      List<EncryptedOutboxEntry>.unmodifiable(_outbox.values);
  List<SyncConflict> get pendingConflicts =>
      List<SyncConflict>.unmodifiable(_conflicts.values);
  Map<String, SyncLocalEntityRecord> get localSnapshot =>
      Map<String, SyncLocalEntityRecord>.unmodifiable(_localStore);
  Set<String> get migratedEntityKeys => Set<String>.unmodifiable(_migratedKeys);

  void setEnabled(bool enabled) {
    if (isMandatory) return;
    if (_enabled == enabled) return;
    _enabled = enabled;
    _status = enabled ? ZkSyncStatus.idle : ZkSyncStatus.disabled;
    notifyListeners();
  }

  /// Calcula backoff exponencial acotado para reintentos de red.
  Duration computeBackoff(int attemptCount) {
    final factor = math.pow(2, math.max(0, attemptCount - 1)).toInt();
    final rawMs = baseBackoff.inMilliseconds * factor;
    final clampedMs = math.min(rawMs, maxBackoff.inMilliseconds);
    return Duration(milliseconds: clampedMs);
  }

  /// Registra un cambio local, lo cifra inmediatamente con [ZkEntityCipher] y
  /// lo encola en el outbox cifrado (cero texto plano en cola).
  Future<EncryptedOutboxEntry> enqueueLocalChange({
    required ZkEntityType entityType,
    required String entityId,
    required Map<String, dynamic> payload,
    DateTime? updatedAt,
    DateTime? deletedAt,
  }) async {
    final now = (updatedAt ?? _clock()).toUtc();
    final key = '${entityType.wireName}:$entityId';
    final existing = _localStore[key];
    final queued = _outbox[key];

    // Si ya había un cambio pendiente sin subir, conserva el baseVersion original.
    final baseVersion = queued?.baseVersion ?? (existing?.version ?? 0);
    final nextVersion = baseVersion + 1;

    final blob = await cipher.encrypt(
      entityType: entityType,
      entityId: entityId,
      version: nextVersion,
      payload: payload,
      updatedAt: now,
      deletedAt: deletedAt?.toUtc(),
    );

    _localStore[key] = SyncLocalEntityRecord(
      entityType: entityType,
      entityId: entityId,
      version: baseVersion, // versión confirmada en nube hasta push OK
      payload: Map<String, dynamic>.from(payload),
      updatedAt: now,
      deletedAt: deletedAt?.toUtc(),
    );

    final entry = EncryptedOutboxEntry(
      blob: blob,
      baseVersion: baseVersion,
      queuedAt: now,
    );
    _outbox[key] = entry;
    notifyListeners();
    return entry;
  }

  /// Elimina una nota con tombstone y propaga tombstones en cascada a todos sus
  /// fragmentos locales asociados (`note_id == noteId`).
  Future<int> deleteNoteWithCascadeTombstones(String noteId) async {
    final now = _clock().toUtc();
    var tombstoned = 0;

    final noteKey = '${ZkEntityType.note.wireName}:$noteId';
    final noteRec = _localStore[noteKey];
    if (noteRec != null && noteRec.deletedAt == null) {
      await enqueueLocalChange(
        entityType: ZkEntityType.note,
        entityId: noteId,
        payload: {
          ...noteRec.payload,
          'deleted_at': now.toIso8601String(),
        },
        updatedAt: now,
        deletedAt: now,
      );
      tombstoned++;
    }

    final fragments = _localStore.values
        .where(
          (r) =>
              r.entityType == ZkEntityType.fragment &&
              r.deletedAt == null &&
              (r.payload['note_id'] == noteId ||
                  r.payload['noteId'] == noteId),
        )
        .toList(growable: false);

    for (final frag in fragments) {
      await enqueueLocalChange(
        entityType: ZkEntityType.fragment,
        entityId: frag.entityId,
        payload: {
          ...frag.payload,
          'deleted_at': now.toIso8601String(),
        },
        updatedAt: now,
        deletedAt: now,
      );
      tombstoned++;
    }
    return tombstoned;
  }

  /// Ejecuta un ciclo completo push + pull con resolución de conflictos y
  /// reintentos con backoff.
  Future<SyncCycleReport> syncNow({bool ignoreBackoff = false}) async {
    if (!isEnabled) {
      return const SyncCycleReport(
        pushedCount: 0,
        pulledCount: 0,
        autoMergedCount: 0,
        conflictsCount: 0,
        deferredRetryCount: 0,
      );
    }

    _status = ZkSyncStatus.syncing;
    _lastError = null;
    notifyListeners();

    var pushed = 0;
    var pulled = 0;
    var autoMerged = 0;
    var deferred = 0;

    try {
      // 1. Push del outbox cifrado.
      final now = _clock();
      final entries = _outbox.values.toList(growable: false);
      for (final entry in entries) {
        if (!ignoreBackoff &&
            entry.nextRetryAt != null &&
            entry.nextRetryAt!.isAfter(now)) {
          deferred++;
          continue;
        }

        try {
          final outcome = await transport.pushBlob(
            userId: userId,
            blob: entry.blob,
            baseVersion: entry.baseVersion,
          );

          if (outcome.accepted) {
            final acceptedVersion = outcome.acceptedVersion ?? entry.blob.version;
            final local = _localStore[entry.entityKey];
            if (local != null) {
              _localStore[entry.entityKey] = SyncLocalEntityRecord(
                entityType: local.entityType,
                entityId: local.entityId,
                version: acceptedVersion,
                payload: local.payload,
                updatedAt: entry.blob.updatedAt,
                deletedAt: entry.blob.deletedAt,
              );
            }
            _outbox.remove(entry.entityKey);
            pushed++;
          } else if (outcome.conflictRemoteBlob != null) {
            final merged = await _handlePushConflict(
              entry,
              outcome.conflictRemoteBlob!,
            );
            if (merged) {
              autoMerged++;
              pushed++;
            }
          }
        } catch (e) {
          final nextAttempt = entry.attemptCount + 1;
          final delay = computeBackoff(nextAttempt);
          _outbox[entry.entityKey] = entry.copyWith(
            attemptCount: nextAttempt,
            nextRetryAt: _clock().add(delay),
          );
          deferred++;
          _lastError = 'Sync push aplazado: ${e.runtimeType}';
        }
      }

      // 2. Pull incremental paginado por cursor.
      var hasMore = true;
      while (hasMore) {
        final page = await transport.pullBlobs(
          userId: userId,
          cursor: _pullCursor,
        );
        for (final remoteBlob in page.blobs) {
          await _applyPulledBlob(remoteBlob);
          pulled++;
        }
        _pullCursor = page.nextCursor;
        hasMore = page.hasMore;
      }

      _lastSyncAt = _clock();
      _status = _conflicts.isNotEmpty
          ? ZkSyncStatus.conflictPending
          : (deferred > 0 ? ZkSyncStatus.error : ZkSyncStatus.idle);
      notifyListeners();

      return SyncCycleReport(
        pushedCount: pushed,
        pulledCount: pulled,
        autoMergedCount: autoMerged,
        conflictsCount: _conflicts.length,
        deferredRetryCount: deferred,
      );
    } catch (e) {
      _lastError = 'Error de sincronización: ${e.runtimeType}';
      _status = ZkSyncStatus.error;
      notifyListeners();
      return SyncCycleReport(
        pushedCount: pushed,
        pulledCount: pulled,
        autoMergedCount: autoMerged,
        conflictsCount: _conflicts.length,
        deferredRetryCount: deferred + 1,
      );
    }
  }

  /// Resuelve un conflicto pendiente según la decisión del usuario.
  Future<void> resolveConflict(
    String entityKey,
    SyncConflictResolution resolution,
  ) async {
    final conflict = _conflicts.remove(entityKey);
    if (conflict == null) return;

    switch (resolution) {
      case SyncConflictResolution.keepRemote:
        _localStore[entityKey] = SyncLocalEntityRecord(
          entityType: conflict.entityType,
          entityId: conflict.entityId,
          version: conflict.remoteVersion,
          payload: Map<String, dynamic>.from(conflict.remotePayload),
          updatedAt: conflict.remoteUpdatedAt,
          deletedAt: conflict.isRemoteTombstone ? conflict.remoteUpdatedAt : null,
        );
        _outbox.remove(entityKey);

      case SyncConflictResolution.keepLocal:
        final nextVersion = conflict.remoteVersion + 1;
        final now = _clock();
        final blob = await cipher.encrypt(
          entityType: conflict.entityType,
          entityId: conflict.entityId,
          version: nextVersion,
          payload: conflict.localPayload,
          updatedAt: now,
        );
        _localStore[entityKey] = SyncLocalEntityRecord(
          entityType: conflict.entityType,
          entityId: conflict.entityId,
          version: conflict.remoteVersion,
          payload: Map<String, dynamic>.from(conflict.localPayload),
          updatedAt: now,
        );
        _outbox[entityKey] = EncryptedOutboxEntry(
          blob: blob,
          baseVersion: conflict.remoteVersion,
          queuedAt: now,
        );

      case SyncConflictResolution.keepBoth:
        // Conserva el remoto bajo el ID original y clona el local en un ID
        // nuevo determinístico para no perder jamás texto clínico.
        _localStore[entityKey] = SyncLocalEntityRecord(
          entityType: conflict.entityType,
          entityId: conflict.entityId,
          version: conflict.remoteVersion,
          payload: Map<String, dynamic>.from(conflict.remotePayload),
          updatedAt: conflict.remoteUpdatedAt,
          deletedAt: conflict.isRemoteTombstone ? conflict.remoteUpdatedAt : null,
        );
        _outbox.remove(entityKey);

        final copyId = '${conflict.entityId}__conflict_copy';
        final copyPayload = Map<String, dynamic>.from(conflict.localPayload)
          ..['id'] = copyId;
        await enqueueLocalChange(
          entityType: conflict.entityType,
          entityId: copyId,
          payload: copyPayload,
        );
    }

    _status = _conflicts.isNotEmpty
        ? ZkSyncStatus.conflictPending
        : ZkSyncStatus.idle;
    notifyListeners();
  }

  /// Migración one-time y reanudable de entidades locales v2 a blobs cifrados.
  ///
  /// Si falla en medio de la ejecución, las entidades ya migradas quedan
  /// registradas en [migratedEntityKeys] y al reanudar no se duplican.
  Future<V2MigrationReport> migrateLocalEntitiesV2(
    List<LocalV2MigrationItem> items, {
    int? stopAfterForTest,
  }) async {
    var migrated = 0;
    var skipped = 0;

    for (final item in items) {
      if (_migratedKeys.contains(item.entityKey)) {
        skipped++;
        continue;
      }
      if (stopAfterForTest != null && migrated >= stopAfterForTest) {
        return V2MigrationReport(
          migratedCount: migrated,
          skippedAlreadyMigrated: skipped,
          totalItems: items.length,
          completed: false,
        );
      }

      await enqueueLocalChange(
        entityType: item.entityType,
        entityId: item.entityId,
        payload: item.payload,
        updatedAt: item.updatedAt,
        deletedAt: item.deletedAt,
      );
      _migratedKeys.add(item.entityKey);
      migrated++;
    }

    await syncNow(ignoreBackoff: true);
    return V2MigrationReport(
      migratedCount: migrated,
      skippedAlreadyMigrated: skipped,
      totalItems: items.length,
      completed: true,
    );
  }

  Future<bool> _handlePushConflict(
    EncryptedOutboxEntry entry,
    EncryptedEntity remoteBlob,
  ) async {
    final localPayload = await cipher.decrypt(entry.blob);
    final remotePayload = await cipher.decrypt(remoteBlob);
    final isRemoteTombstone = remoteBlob.deletedAt != null;

    // Intento de merge automático campo a campo para Notas no eliminadas
    // cuando las ediciones modifican campos disjuntos en `values`.
    if (!isRemoteTombstone && entry.blob.entityType == ZkEntityType.note) {
      final mergedPayload = _tryMergeDisjointNoteFields(
        localPayload: localPayload,
        remotePayload: remotePayload,
      );
      if (mergedPayload != null) {
        final nextVersion = remoteBlob.version + 1;
        final now = _clock();
        final mergedBlob = await cipher.encrypt(
          entityType: ZkEntityType.note,
          entityId: entry.blob.entityId,
          version: nextVersion,
          payload: mergedPayload,
          updatedAt: now,
        );
        final retry = await transport.pushBlob(
          userId: userId,
          blob: mergedBlob,
          baseVersion: remoteBlob.version,
        );
        if (retry.accepted) {
          _localStore[entry.entityKey] = SyncLocalEntityRecord(
            entityType: ZkEntityType.note,
            entityId: entry.blob.entityId,
            version: retry.acceptedVersion ?? nextVersion,
            payload: mergedPayload,
            updatedAt: now,
          );
          _outbox.remove(entry.entityKey);
          return true;
        }
      }
    }

    // Conflicto real: pasa a resolución explícita en UI (sin perder ningún texto).
    _conflicts[entry.entityKey] = SyncConflict(
      entityType: entry.blob.entityType,
      entityId: entry.blob.entityId,
      localPayload: localPayload,
      remotePayload: remotePayload,
      localVersion: entry.blob.version,
      remoteVersion: remoteBlob.version,
      localUpdatedAt: entry.blob.updatedAt,
      remoteUpdatedAt: remoteBlob.updatedAt,
      isRemoteTombstone: isRemoteTombstone,
    );
    _outbox.remove(entry.entityKey);
    return false;
  }

  Future<void> _applyPulledBlob(EncryptedEntity remoteBlob) async {
    final key = '${remoteBlob.entityType.wireName}:${remoteBlob.entityId}';
    final existing = _localStore[key];
    if (existing != null && existing.version >= remoteBlob.version) {
      return;
    }
    if (_outbox.containsKey(key) || _conflicts.containsKey(key)) {
      // Se resolverá en el siguiente push o resolución explícita de conflicto.
      return;
    }

    final payload = await cipher.decrypt(remoteBlob);
    _localStore[key] = SyncLocalEntityRecord(
      entityType: remoteBlob.entityType,
      entityId: remoteBlob.entityId,
      version: remoteBlob.version,
      payload: payload,
      updatedAt: remoteBlob.updatedAt,
      deletedAt: remoteBlob.deletedAt,
    );
  }

  /// Mezcla automática segura de dos payloads de nota si sus mapas `values`
  /// solo tocan claves disjuntas (o con valores idénticos) y no colisionan en
  /// el título. Devuelve `null` si existe cualquier colisión real.
  static Map<String, dynamic>? _tryMergeDisjointNoteFields({
    required Map<String, dynamic> localPayload,
    required Map<String, dynamic> remotePayload,
  }) {
    if (localPayload['title'] != remotePayload['title']) return null;
    final localValues = localPayload['values'];
    final remoteValues = remotePayload['values'];
    if (localValues is! Map || remoteValues is! Map) return null;

    final mergedValues = <String, dynamic>{};
    for (final entry in remoteValues.entries) {
      mergedValues[entry.key.toString()] = entry.value;
    }
    for (final entry in localValues.entries) {
      final k = entry.key.toString();
      if (mergedValues.containsKey(k) && mergedValues[k] != entry.value) {
        return null; // Colisión en el mismo campo -> conflicto manual.
      }
      mergedValues[k] = entry.value;
    }

    return <String, dynamic>{
      ...remotePayload,
      ...localPayload,
      'values': mergedValues,
    };
  }
}
