# Almacenamiento web cifrado y modo nube obligatorio — MedNexo PWA (#250)

## 1. Principio arquitectónico: nube ZK como fuente de verdad

A diferencia de Android/iOS (donde SQLCipher local es fuente primaria offline-first), en **Web / PWA** la nube cifrada de extremo a extremo (ZK) es **obligatoria y fuente única de verdad**. Cualquier dato guardado en el navegador es una **caché cifrada y descartable**.

## 2. Limitaciones de Safari iOS (eviction ~7 días)

- WebKit / Safari iOS puede expulsar IndexedDB, OPFS y CacheStorage de un origen tras aproximadamente **7 días sin interacción** (Intelligent Tracking Prevention / cuota de almacenamiento).
- `navigator.storage.persist()` se solicita únicamente como **best-effort** (`EncryptedWebCacheStore.tryRequestPersistentStorage()`); la aplicación **nunca** asume que conceda persistencia garantizada.
- Cuando se detecta la desaparición del marcador sentinel (`detectEvictionAndResync()`), la PWA registra el evento y re-descarga automáticamente los blobs cifrados desde la nube ZK sin pérdida de datos clínicos.

## 3. Garantías de privacidad en el navegador

| Superficie | Permitido | Prohibido |
|---|---|---|
| **IndexedDB / OPFS** (`WebEncryptedBlobBackend`) | Solo blobs `EncryptedEntity` (AES-256-GCM + AAD) y sentinel opaco | Texto clínico en claro, índices FTS en claro |
| **RAM** | Descifrado al vuelo para renderizado y `searchInRam()` | Persistir resultados o índices en disco |
| **CacheStorage** (`sw.js`) | Solo app shell estático | Respuestas `/v1/*`, headers `Authorization`, PHI |
| **`localStorage`** | Preferencias puramente cosméticas no sensibles (tema) | **PROHIBIDO** para PHI, notas, claves ZK o tokens de sesión |

## 4. Modo "solo nube" y cierre de sesión

- El usuario puede activar `setCloudOnlyMode(true)` (o operar así automáticamente si la cuota está restringida): la caché local se vacía y las lecturas/búsquedas se atienden directamente desde la nube cifrada.
- Al cerrar sesión (`clearOnLogout()`), se purga toda la caché cifrada y se invoca `onClearSessionKeys` para destruir la Master Key y los tokens en memoria.
