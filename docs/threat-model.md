# Threat Model — MedNexo (STRIDE · SEC-18 / #139)

> Modelo de amenazas vivo por componente para MedNexo (Android, iOS, PWA/Web, API Go, Servicio de IA/RAG, Nube Zero-Knowledge, Sync y CI/Supply Chain). Referencia de controles contra los hallazgos **SEC-01…SEC-18** y **OWASP ASVS**.

## 1. Activos críticos y fronteras de confianza

| Activo | Sensibilidad | Ubicación autorizada | Prohibido en |
|---|---|---|---|
| **PHI / Texto clínico** (notas, pacientes, encuentros, fragmentos) | Crítica | SQLCipher local (nativo), RAM (PWA), blobs cifrados ZK en nube | Logs, telemetría, CacheStorage, `localStorage`, URLs, errores HTTP |
| **Master Key (MK) / Clave SQLCipher / Frase 24 palabras** | Crítica | Keystore/Keychain nativo, RAM efímera, papel del usuario | Servidor, backups sin cifrar, `localStorage`, logs |
| **Tokens de sesión (Access / Refresh JWT)** | Alta | Keystore/Keychain (nativo), cookie HttpOnly / RAM (web) | `localStorage`, logs, query strings |
| **Artefactos multimedia temporales (fotos, audio, PDF/DOCX)** | Alta | Directorio temporal borrado tras uso (`TempFileCleaner`), memoria efímera en servidor con TTL | Almacenamiento persistente público, backups cloud |
| **Corpus RAG clínico y artefactos de modelos** | Media | Firmado (`rag.lock.json` + Ed25519) / SHA-256 (`models.lock.json`) | Descargas no verificadas en producción |

## 2. Análisis STRIDE por componente

### 2.1 App Nativa (Android / iOS)
| Amenaza (STRIDE) | Escenario de ataque | Controles implementados | Regresión automatizada |
|---|---|---|---|
| **S**poofing | Suplantación de sesión o servidor MITM | JWT + refresh rotation; HTTPS obligatorio + allowlist (`ServerUrl`, `#124`) + SPKI pinning con backup/fail-open (`#151`) | `tls_pinning_test.dart`, `security_regression_suite_test.dart` |
| **T**ampering | Modificación de BD local o APK en dispositivo rooteado | SQLCipher AES-256 + detección heurística anti-root con degradación segura (`DeviceHardeningController`, `#138`) | `device_hardening_test.dart` |
| **R**epudiation | Acciones clínicas o de cuenta sin trazabilidad | `audit_log` sin PII en API; timestamps UTC y versiones monotónicas en entidades | Tests de auditoría API |
| **I**nformation Disclosure | Captura de pantalla, recents switcher, residuos temporales, backups Android | `FLAG_SECURE` + blur en segundo plano (`#138`); `TempFileCleaner` en arranque/logout (`#32`); `allowBackup="false"`; wipe criptográfico (`#40`) | `device_hardening_test.dart`, `temp_file_cleaner_test.dart`, `user_data_wipe_service_test.dart` |
| **D**enial of Service | Pin TLS caducado bloqueando consulta clínica | Pinning con 2+ pins + `expiresAt` fail-open controlado; SQLCipher offline nunca depende de red (`#151`) | `tls_pinning_test.dart` |
| **E**levation of Privilege | Dispositivo comprometido intentando subir datos o eludir consentimiento | Consentimiento granular revocable (`PrivacySettings`, `#36`); bloqueo opcional de funciones remotas en dispositivo comprometido | `privacy_onboarding_and_consent_test.dart` |

### 2.2 PWA / Web (Chrome y Safari iOS)
| Amenaza (STRIDE) | Escenario de ataque | Controles implementados | Regresión automatizada |
|---|---|---|---|
| **S**poofing / **E**levation | Robo de refresh token o CSRF desde otro origen | Prohibido `localStorage` para tokens/PHI (`#250`); `Cross-Origin-Resource-Policy: same-origin`; CORS/CSRF estrictos | `pwa_shell_and_sw_test.dart`, `web_encrypted_storage_test.dart` |
| **T**ampering / XSS / Clickjacking | Inyección de script o incrustación en iframe malicioso | `Content-Security-Policy` estricta (`object-src 'none'`, `frame-ancestors 'none'`, `base-uri 'self'`), `X-Frame-Options: DENY` (`#249`) | `pwa_shell_and_sw_test.dart`, `security_regression_suite_test.dart` |
| **I**nformation Disclosure | PHI persistido en CacheStorage, IndexedDB o `localStorage` | Service Worker solo cachea app shell y excluye `/v1/`, `Authorization` y `no-store` (`#249`); IndexedDB guarda solo blobs `EncryptedEntity` y búsqueda solo en RAM (`#250`) | `pwa_shell_and_sw_test.dart`, `web_encrypted_storage_test.dart` |
| **D**enial of Service | Expulsión de almacenamiento en Safari iOS (~7 días) | Nube ZK obligatoria como fuente de verdad; detección de eviction + re-sync automático (`#250`) | `web_encrypted_storage_test.dart` |

#### Limitaciones documentadas de la PWA (aceptadas por diseño)
1. **Sin `FLAG_SECURE`:** los navegadores no pueden bloquear capturas de pantalla ni miniaturas del selector de apps.
2. **Almacenamiento evictable:** Safari iOS puede purgar IndexedDB/OPFS tras ~7 días de inactividad; `navigator.storage.persist()` es solo best-effort.
3. **Sin grabación de audio en segundo plano:** restringida por el sistema operativo móvil en navegadores.
4. **Sin certificate pinning SPKI:** la confianza TLS recae en el trust store del navegador + HSTS preload (`#151`).

### 2.3 Nube Zero-Knowledge, KDF y Motor de Sync (`#251`, `#252`, `#254`)
| Amenaza (STRIDE) | Escenario de ataque | Controles implementados | Regresión automatizada |
|---|---|---|---|
| **T**ampering (Blob swapping / Replay) | Servidor o atacante mueve un ciphertext entre `entity_id`, `entity_type`, `version` o `user_id` | AES-256-GCM con **AAD canónico** (`user_id`, `entity_type`, `entity_id`, `version`, `key_version`) y HKDF por entidad (`ZkEntityCipher`) | `zk_entity_cipher_test.dart`, `security_regression_suite_test.dart` |
| **T**ampering (KDF downgrade / DoS / salt fijo) | Parámetros KDF degradados, excesivos (DoS) o salt reutilizado | Validación estricta de rangos en `ZkKdfParams` (Argon2id/PBKDF2 mínimos y máximos) y salt aleatorio ≥ 16 bytes por usuario (`ZkKdf`) | `zk_kdf_and_wrap_test.dart`, `security_regression_suite_test.dart` |
| **I**nformation Disclosure (Metadata / IDOR) | Acceso cruzado entre usuarios o fuga en outbox/logs | Partición estricta por `user_id` en API + verificación criptográfica AAD; outbox almacena solo `EncryptedEntity` sin texto plano (`#254`) | `zk_sync_engine_test.dart`, `security_regression_suite_test.dart` |
| **T**ampering / **D**oS (Tombstone abuse / Conflictos) | Pérdida silenciosa de texto o duplicación tras caída de red | Concurrencia optimista (`base_version`/409), merge campo-a-campo seguro, "conservar ambos", aviso explícito en delete-vs-edit y migración v2 reanudable (`#254`) | `zk_sync_engine_test.dart` |

### 2.4 API Go (`apps/api`) y Media Server-AI / RAG (`services/ai`)
| Amenaza (STRIDE) | Escenario de ataque | Controles implementados | Verificación |
|---|---|---|---|
| **S**poofing (Fuerza bruta) | Ataques de diccionario en login / reset de contraseña | Rate limiting + lockout progresivo en Postgres/Redis (ADR 0013) | `apps/api` security tests (`api-security` en CI) |
| **I**nformation Disclosure (IDOR / `SERVER_AI_ENABLED=false`) | Acceso a `jobs` de otro usuario o exposición de rutas clínicas con IA desactivada | Comprobación de ownership por `user_id` en `jobs`; gating estricto de rutas cuando `SERVER_AI_ENABLED=false`; sin PHI en `result`/`error`/`mapping` | `apps/api` + `services/ai` tests en `ci/required` |
| **T**ampering / **E**levation (Uploads / SSRF / ffmpeg) | Archivos maliciosos (polyglots, bombas de descompresión), SSRF en URLs, flags peligrosos en ffmpeg | Validación de magic bytes y límites de tamaño/duración, sin fetch de URLs arbitrarias, ejecución aislada de ffmpeg con TTL estricto | `services/ai` security tests + `bandit` |
| **T**ampering / **I**nformation Disclosure (DeID / RAG / LLM) | Fuga de PII hacia LLM, prompt injection, exfiltración del corpus o citas falsas | Filtro PII local fail-closed (`PiiFilter`) + gateway DeID en servidor; corpus RAG firmado con Ed25519 (`scripts/rag/check.py`); salida estructurada con citas verificadas contra chunks recuperados | `pii_corpus_test.dart`, `security_regression_suite_test.dart`, `rag-check` |

### 2.5 Infraestructura y Cadena de Suministro (CI/CD)
| Amenaza (STRIDE) | Controles implementados | Verificación |
|---|---|---|
| **T**ampering en dependencias / imágenes | GitHub Actions fijadas por SHA, imágenes Docker por digest, lockfiles Python con `--require-hashes`, modelos con SHA-256 (`models.lock.json`) | `scripts/security/check-action-pins.sh`, `check-image-pins.sh`, `gitleaks`, `trivy`, `govulncheck`, `gosec`, `pip-audit`, `bandit` (`docs/security-ci.md`) |

## 3. Mapa de regresión en `ci/required`

| Suite | Comando / Job | Cobertura |
|---|---|---|
| Mobile Security Regression | `flutter test test/security/` (job `mobile`) | DeID adversarial fuzzing, ZK blob swapping/AAD/KDF, IDOR 2-usuarios en sync, PWA no-PHI/CSP/SW, TLS allowlist & SPKI pinning, SEC-17 `FLAG_SECURE` & anti-root |
| API Security | `go test ./...` + `govulncheck` + `gosec` (`api`, `api-security`) | Lockout, IDOR `jobs`, `SERVER_AI_ENABLED=false`, `audit_log` |
| AI Security | `pytest` + `pip-audit` + `bandit` (`ai`, `ai-security`) | Uploads, DeID server, RAG/LLM, TTL |
| Supply Chain & RAG | `security`, `rag` | Pins SHA/digest, `gitleaks`, `trivy`, `scripts/rag/check.py` |
