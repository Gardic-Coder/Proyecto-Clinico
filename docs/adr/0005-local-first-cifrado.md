# ADR 0005 — Pivote Local-First Estricto, Cifrado Local y Recuperación de Clave

> **Actualización 2026-12-05:** el [ADR 0019](0019-ia-servidor-seudonimizada-tee-cuotas.md) matiza §2.1: la IA de servidor puede recibir texto clínico **seudonimizado** con opt-in, mapping local y TEE para proveedores externos. El principio local-first y el cifrado local siguen vigentes.

> **Actualización 2026-12-05 (ADR 0018):** la PWA usa nube cifrada obligatoria; Android/iOS conservan local-first con sync opt-in. El servidor solo almacena **blobs cifrados que no puede leer**. La recuperación de §2.4 se amplía: con nube ZK + frase, el usuario puede recuperar sin que el servidor pueda descifrar. Ver [ADR 0018](0018-pwa-ios-nube-zero-knowledge.md) §2.4/§2.7.

- **Estado:** Aceptado (MVP — Olas 0 a 3)
- **Issue:** [#3](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/3) (`0.2`)
- **Desbloquea:** `#5` (`lane/backend`), `#8` y `#15` (`lane/storage`), `#10` (`lane/backend`), `#32`, `#36`, `#37`, `#38`, `#39`, `#40`

---

## 1. Contexto

En Fase 1, la arquitectura contemplaba procesamiento de audio e imágenes en servidor mediante `Go API + Redis/asynq + MinIO + Python FastAPI` con anonimización previa en tres puertas ([ADR 0002](0002-ai-stateless.md), [ADR 0003](0003-anonimizacion-tres-puertas.md), [ADR 0004](0004-presupuesto-ram.md)).

Para el MVP de **MedNexo** (beta selecta y publicación inicial en Play Store), se adopta un **pivote local-first estricto**:
1. El producto debe ser **100 % útil offline y sin IA** (notas clínicas, plantillas editables, calculadoras y exportación PDF).
2. El servidor debe operar con **cero PII de pacientes y cero contenido clínico** en base de datos, almacenamiento de objetos, colas y logs.
3. Toda la información clínica debe permanecer cifrada en el dispositivo del profesional bajo control exclusivo del usuario.

---

## 2. Decisión

### 2.1 Principio Rector: Datos Clínicos Solo en el Dispositivo

- **Cero almacenamiento clínico en servidor:** Postgres, logs y cualquier almacenamiento remoto del backend MVP **no reciben ni persisten** historias clínicas, notas, campos de plantillas, nombres/cédulas de pacientes, audios, imágenes ni PDFs.
- **Módulos de IA de servidor en pausa (dormidos):** Para el MVP (`#5`), los flujos `/v1/jobs`, `MinIO`, `Redis/asynq` y `services/ai` (`ai-ocr`, `ai-asr`) quedan **deshabilitados/dormidos en el despliegue MVP**, pero **no se eliminan del repositorio** para facilitar su reintegración en etapas avanzadas post-MVP.
- **Condición obligatoria para reactivación futura:** Cualquier reactivación de IA remota post-MVP requerirá:
  1. Opt-in explícito del profesional en ajustes de privacidad.
  2. Cumplimiento estricto del [ADR 0003](0003-anonimizacion-tres-puertas.md) (tres puertas con **0 fugas** verificadas en `make bench-deid-hard`).
  3. Actualización previa de la declaración *Data Safety* de Google Play (`#38`).

### 2.2 Estrategia de Cifrado Local en el Dispositivo

Estos requisitos son la línea base obligatoria para el spike de almacenamiento (`#8`) y la implementación de persistencia (`#15`):

1. **Base de datos cifrada en reposo:**
   - Motor elegido tras el spike `#8` ([ADR 0009](0009-eleccion-bd-local-cifrada.md)): **Drift + `SQLite3MultipleCiphers` (`sqlite3mc` vía Dart build hooks)** configurado en modo **SQLCipher v4** (AES-256-CBC con HMAC-SHA512 por página), sustituyendo el paquete obsoleto `sqlcipher_flutter_libs` (`0.7.0+eol`).
   - Garantiza cifrado autenticado de datos e índices (incluyendo `FTS5`), migraciones versionadas transaccionales y compatibilidad con páginas de **16 KB** en Android (`#37`).
   - Prohibido escribir metadatos clínicos, índices de búsqueda o copias temporales en texto plano fuera de la BD cifrada.
2. **Gestión de la Clave de Cifrado de Datos (DEK):**
   - En el primer uso se genera una **DEK aleatoria de 256 bits** mediante `CSPRNG` del sistema.
   - La DEK es **independiente de la contraseña de la cuenta** en el servidor, de modo que cambiar la contraseña en `#10` o trabajar sin conexión no requiere re-cifrar la base local.
   - En apertura de la BD, la DEK de 256 bits se entrega directamente como clave raw (`PRAGMA key = "x'...'"` en SQLCipher), evitando latencia innecesaria de KDF en cada arranque sobre una clave ya de alta entropía.
3. **Custodia en Hardware (`Keystore`):**
   - La DEK se almacena exclusivamente en **Android Keystore** (respaldado por TEE/StrongBox cuando esté disponible) a través de `flutter_secure_storage`.
   - Los tokens de sesión (`access_token`, `refresh_token`) deben migrar de `SharedPreferences` a `flutter_secure_storage` antes del corte de beta.

### 2.3 Superficie de Ataque y Fugas del Sistema Operativo

1. **Exclusión total de backups del SO (`AndroidManifest.xml`):**
   - Configurar `android:allowBackup="false"`.
   - Configurar `android:dataExtractionRules` (Android 12+ / API 31+) y `android:fullBackupContent` (API ≤ 30) excluyendo explícitamente archivos de BD (`.db`, `-wal`, `-shm`), `flutter_secure_storage` y directorios temporales tanto de *cloud backup* como de transferencia dispositivo-a-dispositivo (*D2D*).
2. **Archivos temporales efímeros (`#32`, `#23`, `#24`):**
   - Audios, imágenes capturadas y PDFs generados o importados residen únicamente en almacenamiento privado interno (`cache`/`tmp` de la app), nunca en almacenamiento externo compartido ni galería.
   - Se eliminan inmediatamente al finalizar el flujo y se ejecuta una rutina de limpieza de huérfanos en cada arranque de la app.
3. **Protección de pantalla (`FLAG_SECURE`):**
   - Activar `FLAG_SECURE` por defecto en todas las pantallas con contenido clínico (notas, editor, detalle, vista previa PDF) para bloquear capturas de pantalla y evitar que Android muestre miniaturas clínicas en el selector de aplicaciones recientes.
   - Mantener la protección de pantalla documentada en los ajustes de privacidad (`#14`, `#36`).
4. **Bloqueo local (post-MVP / opcional):**
   - La arquitectura permite añadir bloqueo biométrico o PIN del dispositivo al reanudar tras inactividad sin alterar el esquema de claves.

### 2.4 Política de Recuperación de Clave, Migración y Borrado

1. **Recuperación Zero-Knowledge:**
   - En Android/iOS **sin sync**, ni el servidor de MedNexo ni el equipo de desarrollo almacenan copias de la DEK ni de los datos clínicos. Si el usuario pierde el teléfono, desinstala la app o borra sus datos sin un backup `.mnx`, **la información clínica es irrecuperable**.
   - Con sync/PWA ([ADR 0018](0018-pwa-ios-nube-zero-knowledge.md) §2.7), el servidor solo almacena **blobs cifrados** y la MK envuelta. El usuario puede recuperar con su contraseña o su frase de recuperación; el servidor no puede descifrar sin ellas.
   - Esto debe comunicarse explícitamente en el onboarding (`#36`) y en la Política de Privacidad (`#38`).
2. **Recuperación y cambio de dispositivo vía Backup Portable Cifrado (`#39`):**
   - El usuario puede exportar manualmente un paquete de respaldo cifrado (extensión `.mnx`) protegido con una **frase/contraseña elegida por el usuario** al momento de exportar (mínimo recomendado: 10–12 caracteres).
   - **Especificación criptográfica del backup `.mnx`:**
     - Cabecera versionada (`format_version`, `contract_version`, algoritmo KDF y parámetros).
     - **KDF:** `Argon2id` con salt aleatorio de 128 o 256 bits por exportación.
     - **Cifra autenticada:** `AES-256-GCM` con nonce aleatorio de 96 bits sobre un snapshot consistente de la BD (o exportación JSON canónica con verificación de integridad).
   - **Restauración:** en el dispositivo destino, la app solicita la contraseña del backup, verifica la etiqueta de autenticación GCM, valida compatibilidad de versión y **re-cifra** los datos importados bajo la nueva DEK local custodiada por el Keystore de ese dispositivo.
3. **Fallo o corrupción del Keystore:**
   - Ante un error de descifrado al abrir la BD (por ejemplo, tras una actualización anómala de OEM en Android), la app **nunca** debe borrar ni recrear silenciosamente la BD existente. Debe mostrar una pantalla de recuperación que permita restaurar desde un archivo `.mnx` o confirmar explícitamente un reinicio limpio.
4. **Borrado total del usuario / Crypto-Shredding (`#40`):**
   - La acción «Borrar todos los datos» ejecuta en orden:
     1. Cierre seguro de conexiones a la BD local.
     2. Eliminación física de archivos `.db`, `-wal`, `-shm` y archivos temporales/caché.
     3. Destrucción de la DEK en `Android Keystore` (`flutter_secure_storage`).
     4. Limpieza de estado en memoria.

---

## 3. Consecuencias

- **Positivas:**
  - Cumplimiento claro y auditable de privacidad: el servidor no puede filtrar datos clínicos que nunca recibe.
  - Desacopla la seguridad clínica de la disponibilidad de red y del ciclo de vida de la contraseña de cuenta.
  - Mantiene intacta la base de `services/ai` para reintegración controlada post-MVP.
- **Negativas / Trade-offs:**
  - No existe sincronización multi-dispositivo automática en el MVP; el cambio de teléfono depende de backup manual `.mnx` (`#39`).
  - La pérdida de dispositivo + ausencia de backup implica pérdida definitiva de notas locales; exige UX clara en onboarding (`#36`).
  - El spike `#8` debe validar rendimiento de apertura y soporte de páginas de 16 KB en dispositivos reales (`#37`).
