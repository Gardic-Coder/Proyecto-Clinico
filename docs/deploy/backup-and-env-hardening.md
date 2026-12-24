# Hardening de Backups Cifrados/Firmados y Carga Segura de `.env` (SEC-14 / #135)

## 1. Carga segura de `.env` sin ejecución de código

- Los scripts `infra/deploy/deploy.sh`, `backup-postgres.sh` y `restore-postgres.sh` utilizan `infra/deploy/lib-safe-env.sh` (`load_safe_env`) en lugar de `source .env`.
- Solo se admiten claves `[A-Z_][A-Z0-9_]*` y los valores se exportan literalmente: construcciones como `$(...)`, backticks o `; comando` **nunca** se ejecutan.

## 2. Cifrado, firma y custodia fuera de la VPS

- **Cifrado en reposo:** los dumps nunca quedan en claro en disco. Se cifran con `age` (clave pública `BACKUP_AGE_RECIPIENT` en la VPS; identidad privada custodiada **fuera de la VPS** en gestor de secretos/bóveda offline) o con `infra/deploy/backup_crypto.py` (`AES-256-GCM` + AAD con `key_version`).
- **Integridad y autenticidad:** cada artefacto incluye firma criptográfica **Ed25519** (`.sig`) sobre el manifiesto canónico (`ciphertext_sha256`, `key_version`, `size_bytes`, `created_at`). `restore-postgres.sh` rechaza cualquier firma ausente o inválida antes de descifrar.
- **Compatibilidad Zero-Knowledge:** los backups contienen únicamente blobs cifrados y metadatos de sync; **nunca** contienen MK, KEK, claves de recuperación ni frases de 24 palabras de usuarios.

## 3. Política de retención, offsite y rotación de claves

| Capa | Retención | Verificación |
|---|---|---|
| VPS local (`/opt/mednexo/backups`) | 14 días (`BACKUP_RETENTION_DAYS=14`) | Permisos `0700`/`0600` |
| Réplica Offsite (bucket S3 inmutable / cifrado) | 90 días (Object Lock / versionado) | Sincronización diaria tras `backup-postgres.sh` |
| Prueba automatizada `--verify-only` | Semanal (domingos 04:30 UTC vía cron/timer) | Restaura en BD temporal aislada y audita conteos |
| Rotación de claves de backup (`key_version`) | Cada 180 días o ante incidente | Incrementar `BACKUP_KEY_VERSION`, mantener clave previa en bóveda offsite durante 90 días |
