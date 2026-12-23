/// Caché cifrada y descartable para PWA con la nube ZK como fuente de verdad (#250).
///
/// Reglas invariantes de seguridad:
/// - Nunca persiste PHI en claro ni índices de búsqueda en texto plano.
/// - Nunca usa `localStorage` para PHI ni tokens.
/// - Asume que el navegador (en especial Safari iOS tras ~7 días de
///   inactividad) puede expulsar IndexedDB/OPFS en cualquier momento.
/// - `requestPersistentStorage()` es best-effort, nunca una garantía.
/// - Al cerrar sesión limpia la caché cifrada y dispara el borrado de claves.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../security/zk_entity_cipher.dart';
import '../../security/zk_entity_type.dart';

/// Estadísticas de cuota y uso del almacenamiento web cifrado.
class WebStorageQuotaInfo {
  const WebStorageQuotaInfo({
    required this.usedBytes,
    required this.quotaBytes,
    required this.cachedBlobCount,
    required this.persistenceGranted,
    required this.cloudOnlyMode,
  });

  final int usedBytes;
  final int quotaBytes;
  final int cachedBlobCount;
  final bool persistenceGranted;
  final bool cloudOnlyMode;
}

/// Resultado de comprobar integridad/expulsión de caché y resincronizar.
class WebCacheHealthResult {
  const WebCacheHealthResult({
    required this.evictionDetected,
    required this.rehydratedCount,
    required this.cloudOnlyMode,
  });

  final bool evictionDetected;
  final int rehydratedCount;
  final bool cloudOnlyMode;
}

/// Contrato de backend binario/KV para IndexedDB u OPFS en web.
///
/// Prohibido respaldar este contrato con `window.localStorage`.
abstract interface class WebEncryptedBlobBackend {
  Future<void> putBlob(String key, String serializedCipherBlob);
  Future<String?> getBlob(String key);
  Future<void> deleteBlob(String key);
  Future<List<String>> listKeys();
  Future<void> clearAll();
  Future<int> totalBytesUsed();
  Future<int> quotaBytes();

  /// Equivalente a `navigator.storage.persist()`: best-effort, nunca garantía.
  Future<bool> requestPersistentStorage();
}

/// Implementación en memoria de [WebEncryptedBlobBackend] que simula un store
/// IndexedDB/OPFS descartable (incluye [simulateBrowserEviction] para pruebas).
class InMemoryIndexedDbBackend implements WebEncryptedBlobBackend {
  InMemoryIndexedDbBackend({
    this.simulatedQuotaBytes = 50 * 1024 * 1024,
    this.grantPersistence = false,
  });

  final int simulatedQuotaBytes;
  final bool grantPersistence;
  final Map<String, String> _records = <String, String>{};

  /// Inspección de solo lectura de los registros crudos (útil en tests de
  /// seguridad para verificar ausencia absoluta de texto plano).
  Map<String, String> debugDumpRawRecords() =>
      Map<String, String>.unmodifiable(_records);

  /// Simula una expulsión completa por el navegador (p. ej. Safari iOS tras
  /// 7 días de inactividad).
  void simulateBrowserEviction() {
    _records.clear();
  }

  @override
  Future<void> putBlob(String key, String serializedCipherBlob) async {
    _records[key] = serializedCipherBlob;
  }

  @override
  Future<String?> getBlob(String key) async => _records[key];

  @override
  Future<void> deleteBlob(String key) async {
    _records.remove(key);
  }

  @override
  Future<List<String>> listKeys() async => _records.keys.toList(growable: false);

  @override
  Future<void> clearAll() async {
    _records.clear();
  }

  @override
  Future<int> totalBytesUsed() async {
    var total = 0;
    for (final entry in _records.entries) {
      total += utf8.encode(entry.key).length + utf8.encode(entry.value).length;
    }
    return total;
  }

  @override
  Future<int> quotaBytes() async => simulatedQuotaBytes;

  @override
  Future<bool> requestPersistentStorage() async => grantPersistence;
}

/// Caché web cifrada de entidades ZK con detección de expulsión, búsqueda
/// exclusivamente en RAM, modo "solo nube" y borrado en logout (#250).
class EncryptedWebCacheStore extends ChangeNotifier {
  EncryptedWebCacheStore({
    required this.backend,
    required this.cipher,
    this.fetchCloudBlobs,
    this.onClearSessionKeys,
    bool initialCloudOnlyMode = false,
  }) : _cloudOnlyMode = initialCloudOnlyMode;

  static const String _sentinelKey = '__mednexo_cache_sentinel_v1__';

  final WebEncryptedBlobBackend backend;
  final ZkEntityCipher cipher;

  /// Callback a la nube ZK (fuente de verdad) para rehidratar blobs cifrados
  /// tras una expulsión o en modo solo nube.
  final Future<List<EncryptedEntity>> Function()? fetchCloudBlobs;

  /// Callback que destruye claves de sesión/MK en memoria al cerrar sesión.
  final Future<void> Function()? onClearSessionKeys;

  bool _cloudOnlyMode;
  bool _persistenceGranted = false;
  bool _hadCachedData = false;
  DateTime? _lastEvictionDetectedAt;

  bool get cloudOnlyMode => _cloudOnlyMode;
  bool get persistenceGranted => _persistenceGranted;
  DateTime? get lastEvictionDetectedAt => _lastEvictionDetectedAt;

  /// Solicita almacenamiento persistente al navegador como best-effort.
  Future<bool> tryRequestPersistentStorage() async {
    try {
      _persistenceGranted = await backend.requestPersistentStorage();
    } catch (_) {
      _persistenceGranted = false;
    }
    notifyListeners();
    return _persistenceGranted;
  }

  /// Activa o desactiva el modo "solo nube" (sin escribir blobs en IndexedDB).
  Future<void> setCloudOnlyMode(bool enabled) async {
    if (_cloudOnlyMode == enabled) return;
    _cloudOnlyMode = enabled;
    if (enabled) {
      await backend.clearAll();
      _hadCachedData = false;
    }
    notifyListeners();
  }

  static String _storageKey(ZkEntityType type, String entityId) =>
      '${type.wireName}:$entityId';

  /// Cifra el payload clínico con [ZkEntityCipher] y persiste SOLO el blob
  /// cifrado en el backend (salvo en modo solo nube).
  Future<EncryptedEntity> putPlaintextEntity({
    required ZkEntityType entityType,
    required String entityId,
    required int version,
    required Map<String, dynamic> payload,
    DateTime? updatedAt,
    DateTime? deletedAt,
  }) async {
    final blob = await cipher.encrypt(
      entityType: entityType,
      entityId: entityId,
      version: version,
      payload: payload,
      updatedAt: updatedAt,
      deletedAt: deletedAt,
    );
    await putEncryptedBlob(blob);
    return blob;
  }

  /// Persiste un [EncryptedEntity] ya cifrado en la caché local (si no está en
  /// modo solo nube).
  Future<void> putEncryptedBlob(EncryptedEntity blob) async {
    if (_cloudOnlyMode) return;
    await backend.putBlob(
      _storageKey(blob.entityType, blob.entityId),
      jsonEncode(blob.toJson()),
    );
    await backend.putBlob(_sentinelKey, 'ok');
    _hadCachedData = true;
    notifyListeners();
  }

  /// Recupera y descifra en RAM una entidad por tipo e ID.
  /// Si está en modo solo nube o falta en caché, intenta rehidratar desde nube.
  Future<Map<String, dynamic>?> getDecryptedEntity(
    ZkEntityType entityType,
    String entityId,
  ) async {
    if (!_cloudOnlyMode) {
      final raw = await backend.getBlob(_storageKey(entityType, entityId));
      if (raw != null) {
        final blob = EncryptedEntity.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        );
        return cipher.decrypt(blob);
      }
    }

    // Respaldo obligatorio en nube (fuente de verdad).
    final cloud = fetchCloudBlobs;
    if (cloud == null) return null;
    final blobs = await cloud();
    for (final blob in blobs) {
      if (!_cloudOnlyMode) {
        await putEncryptedBlob(blob);
      }
      if (blob.entityType == entityType && blob.entityId == entityId) {
        return cipher.decrypt(blob);
      }
    }
    return null;
  }

  /// Comprueba si el navegador expulsó la caché (sentinel desaparecido) y
  /// re-sincroniza automáticamente desde la nube cifrada.
  Future<WebCacheHealthResult> detectEvictionAndResync() async {
    if (_cloudOnlyMode) {
      return const WebCacheHealthResult(
        evictionDetected: false,
        rehydratedCount: 0,
        cloudOnlyMode: true,
      );
    }

    final sentinel = await backend.getBlob(_sentinelKey);
    final evicted = _hadCachedData && sentinel == null;
    if (!evicted && sentinel != null) {
      return const WebCacheHealthResult(
        evictionDetected: false,
        rehydratedCount: 0,
        cloudOnlyMode: false,
      );
    }

    if (evicted) {
      _lastEvictionDetectedAt = DateTime.now().toUtc();
    }

    final cloud = fetchCloudBlobs;
    if (cloud == null) {
      notifyListeners();
      return WebCacheHealthResult(
        evictionDetected: evicted,
        rehydratedCount: 0,
        cloudOnlyMode: false,
      );
    }

    final cloudBlobs = await cloud();
    for (final blob in cloudBlobs) {
      await putEncryptedBlob(blob);
    }
    notifyListeners();
    return WebCacheHealthResult(
      evictionDetected: evicted,
      rehydratedCount: cloudBlobs.length,
      cloudOnlyMode: false,
    );
  }

  /// Búsqueda clínica descifrando blobs en RAM al vuelo.
  ///
  /// Nunca crea ni persiste un índice de texto plano en IndexedDB/OPFS.
  Future<List<Map<String, dynamic>>> searchInRam(
    String rawQuery, {
    ZkEntityType entityType = ZkEntityType.note,
  }) async {
    final query = _normalize(rawQuery);
    if (query.isEmpty) return const [];

    final blobs = await _loadBlobsForType(entityType);
    final matches = <Map<String, dynamic>>[];

    for (final blob in blobs) {
      if (blob.deletedAt != null) continue;
      final payload = await cipher.decrypt(blob);
      final haystack = _normalize(jsonEncode(payload));
      if (haystack.contains(query)) {
        matches.add(payload);
      }
    }
    return matches;
  }

  Future<List<EncryptedEntity>> _loadBlobsForType(ZkEntityType type) async {
    if (_cloudOnlyMode) {
      final cloud = fetchCloudBlobs;
      if (cloud == null) return const [];
      final all = await cloud();
      return all.where((b) => b.entityType == type).toList(growable: false);
    }

    final prefix = '${type.wireName}:';
    final keys = await backend.listKeys();
    final result = <EncryptedEntity>[];
    for (final key in keys) {
      if (!key.startsWith(prefix)) continue;
      final raw = await backend.getBlob(key);
      if (raw == null) continue;
      result.add(
        EncryptedEntity.fromJson(jsonDecode(raw) as Map<String, dynamic>),
      );
    }
    return result;
  }

  /// Consulta la cuota y el uso actual del almacenamiento web.
  Future<WebStorageQuotaInfo> inspectQuota() async {
    final keys = await backend.listKeys();
    final blobCount = keys.where((k) => k != _sentinelKey).length;
    return WebStorageQuotaInfo(
      usedBytes: await backend.totalBytesUsed(),
      quotaBytes: await backend.quotaBytes(),
      cachedBlobCount: blobCount,
      persistenceGranted: _persistenceGranted,
      cloudOnlyMode: _cloudOnlyMode,
    );
  }

  /// Limpia la caché cifrada descartable (sin perder datos porque la nube es
  /// la fuente de verdad). Devuelve los bytes liberados.
  Future<int> clearDiscardableCache() async {
    final before = await backend.totalBytesUsed();
    await backend.clearAll();
    _hadCachedData = false;
    notifyListeners();
    return before;
  }

  /// Borrado completo al cerrar sesión: elimina toda la caché cifrada y
  /// destruye claves de sesión/MK en memoria.
  Future<void> clearOnLogout() async {
    await backend.clearAll();
    _hadCachedData = false;
    _lastEvictionDetectedAt = null;
    await onClearSessionKeys?.call();
    notifyListeners();
  }

  static String _normalize(String text) {
    return text
        .toLowerCase()
        .replaceAll('á', 'a')
        .replaceAll('é', 'e')
        .replaceAll('í', 'i')
        .replaceAll('ó', 'o')
        .replaceAll('ú', 'u')
        .replaceAll('ñ', 'n')
        .trim();
  }
}
