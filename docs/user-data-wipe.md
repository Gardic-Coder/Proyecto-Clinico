# Borrado total de datos del usuario (#40)

MedNexo implementa borrado total con *crypto-shredding* (ADR 0005 §2.4.4 y
ADR 0018 §2.13) a través de `UserDataWipeService`
(`apps/mobile/lib/storage/user_data_wipe_service.dart`).

## Fases del borrado total

Cada fase se ejecuta de forma aislada y tolerante a fallos parciales, generando
un `UserDataWipeReport` que permite auditar y reintentar pasos fallidos sin
impedir la destrucción criptográfica:

1. **Base de datos clínica y backups de migración (`database_files`):** cierra
   SQLCipher y elimina `.db`, `-wal`, `-shm`, `.bak` y `.mnx` en el directorio
   de soporte (incluido el slot de autoguardado).
2. **Crypto-shredding DEK (`dek_crypto_shred`):** destruye la DEK de 256 bits en
   Keystore/Keychain (`DekManager.destroyDek`).
3. **Claves ZK y licencias locales (`zk_keys_and_licenses`):** elimina envelopes
   de MK (`mednexo.zk.envelope.v1.*`), wrappers de recuperación y tokens de
   licencia local.
4. **Modelos y RAG offline (`models_dlc_rag_cie10`):** elimina `models/`,
   `dlc/`, `rag/` y `cie10/` (Whisper ONNX, embeddings, RAG ligero, índice CIE-10).
5. **Documentos importados/exportados (`imported_and_exported_docs`):** elimina
   `imports/`, `exports/`, `backups/`, `documents/` y archivos clínicos residuales.
6. **Temporales y buffers PII (`temps_and_pii_buffers`):** invoca
   `TempFileCleaner.cleanOnLogout()` para vaciar temporales y buffers en RAM.
7. **Preferencias locales (`local_preferences`):** borra claves de estado clínico,
   DLC, favoritos y búsquedas recientes.
8. **Nube ZK opcional (`cloud_blobs_purge`):** ejecuta el hook de purga remota
   cuando existe sincronización o eliminación de cuenta.
