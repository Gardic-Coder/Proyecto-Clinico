# ADR 0018 — PWA/iOS, nube Zero-Knowledge y sincronización del modelo v2

- **Estado:** Aceptado
- **Fecha:** 2026-12-05
- **Issue:** [#247](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/247)
- **Amenda:**
  - [ADR 0005](0005-local-first-cifrado.md) §2.1 y §2.4 — el local-first estricto se mantiene en Android/iOS, pero la PWA usa nube cifrada obligatoria; la recuperación deja de ser imposible si hay nube ZK + frase.
  - [ADR 0008](0008-recorte-backend-mvp.md) §2.3 — el protocolo de activación de IA de servidor se amplía con la nube ZK y la media transitoria.
  - [ADR 0017](0017-modelo-v2-paciente-fragmento-ancla.md) §2.2 y §2.13 — `Patient` se sincroniza como blob cifrado y la nube retiene blobs cifrados/tombstones, no texto plano.
  - [ADR 0019](0019-ia-servidor-seudonimizada-tee-cuotas.md) §2.4 — se añade la excepción de media transitoria para OCR/ASR de PWA.
- **Relacionado:** [ADR 0003](0003-anonimizacion-tres-puertas.md), [ADR 0005](0005-local-first-cifrado.md), [ADR 0007](0007-telemetria-pii-free.md), [ADR 0008](0008-recorte-backend-mvp.md), [ADR 0009](0009-eleccion-bd-local-cifrada.md), [ADR 0014](0014-tls-trust-store.md), [ADR 0017](0017-modelo-v2-paciente-fragmento-ancla.md), [ADR 0019](0019-ia-servidor-seudonimizada-tee-cuotas.md), [ADR 0020](0020-rag-clinico-licencias-dlc.md).
- **Desbloquea:** #248, #249, #250, #251, #252, #253, #254, #255, #256, #257, #26, #246, #41.

---

## 1. Contexto

El [ADR 0017](0017-modelo-v2-paciente-fragmento-ancla.md) definió el modelo local v2 (`Patient`, `Encounter`, `Note`, `NoteFragment`, `TemplateAnchor`, `Embedding`). El [ADR 0019](0019-ia-servidor-seudonimizada-tee-cuotas.md) definió la IA de servidor con texto seudonimizado, TEE/ZDR y cuotas. El [ADR 0020](0020-rag-clinico-licencias-dlc.md) definió el RAG clínico y el DLC.

Ese conjunto es coherente para una app Android/iOS local-first. No cubre tres necesidades del producto:

1. **PWA/Flutter Web** como canal de beta para iOS y multiplataforma, sin pagar Apple Developer ni depender de una Mac.
2. **Nube cifrada** para que la PWA no pierda datos cuando Safari expulsa el almacenamiento local.
3. **Sincronización multi-dispositivo** para las versiones completas de Android e iOS.

La PWA no puede ejecutar IA local (ML Kit, `sherpa_onnx`, ONNX) y Safari iOS no garantiza almacenamiento persistente. Por tanto, la PWA necesita nube y server-AI. A la vez, el servidor no debe poder leer las notas médicas ni custodiar claves.

Este ADR define la capa que falta y resuelve dos contradicciones con ADRs aceptados:

- **ADR 0017 §2.2** afirma que `Patient` “nunca se sincroniza con el servidor”. La PWA necesita el paciente para el contexto clínico y el filtro PII; además `Note.patient_id` es `NOT NULL`. Sin `Patient` no hay notas sincronizables.
- **ADR 0019 §2.4** afirma que “nunca se envían imágenes, audio ni PDFs originales”. La PWA sin IA local necesita OCR/ASR server-side. Este ADR añade una excepción de **media transitoria** con consentimiento, TTL y cero persistencia.

---

## 2. Decisión

### 2.1 Principios

1. **Local-first en nativo, nube obligatoria en PWA.** Android/iOS siguen siendo útiles sin red; la PWA usa la nube como fuente de verdad y caché local descartable.
2. **Zero-Knowledge en reposo.** El servidor almacena blobs cifrados que no puede descifrar. Nunca custodia MK, KEK, recovery key ni claves de contenido.
3. **TEE ≠ Zero-Knowledge.** El TEE protege el procesamiento de IA de servidor; el cifrado ZK protege el almacenamiento. Son capas distintas y complementarias.
4. **Seudonimización, no anonimización.** El texto que se envía a IA de servidor se tokeniza localmente. Es una reducción de riesgo, no una garantía matemática de anonimato.
5. **Mapping solo en cliente.** El mapping token → valor original vive en RAM del cliente. El servidor solo verifica PII residual y rechaza; no persiste mapping.
6. **Media transitoria con consentimiento.** Audio/imagen para OCR/ASR es la única excepción consciente al principio “no enviar PHI”. Se procesa y se borra; no se persiste ni se registra.
7. **PWA sin IA local.** OCR, ASR, embeddings y RAG de PWA son server-side.
8. **DLC solo nativo.** Android/iOS pueden descargar Offline Plus; la PWA no.
9. **Metadatos mínimos.** El servidor ve IDs opacos, tipo, versión, tamaño y timestamps; nunca título, texto, nombre ni documento.
10. **Fail-closed.** Si el filtro PII, la verificación de integridad o la sesión fallan, no se envía ni se guarda nada.

### 2.2 Objetivos y matriz de plataformas

| Capacidad | Android nativo | PWA / Flutter Web | iOS nativo |
|---|---|---|---|
| IA local (OCR/ASR/embeddings/campos) | Sí: ML Kit / `sherpa_onnx` / ONNX | **No** | Sí, validando plugins iOS |
| IA de servidor | Híbrida, opt-in | **Obligatoria** | Híbrida, opt-in |
| BD local cifrada | SQLCipher + Keystore | IndexedDB/OPFS cifrado, **solo caché** | SQLCipher + Keychain |
| Nube cifrada | Opt-in | **Obligatoria** | Opt-in |
| Búsqueda | FTS5 local | Descifrado en RAM | FTS5 local |
| DLC / Offline Plus | Sí | **No** | Sí, si se valida |
| Distribución | Play Store / APK | URL HTTPS + PWA | Sideload interno → TestFlight futuro |

### 2.3 Límite de confianza

| Dato | Cliente | Servidor | Nunca |
|---|---|---|---|
| Nota en claro | RAM al abrir/editar | **No** | Logs, caché, telemetría |
| Blob cifrado | Cifra/descifra | Almacena `ciphertext`, `iv`, `auth_tag` | — |
| MK / KEK / recovery key | Deriva/custodia | Solo **MK envuelta** + parámetros KDF | MK/KEK/recovery en claro |
| Texto para IA | Seudonimiza/rehidrata | Recibe tokens + texto clínico no identificable | Mapping reversible |
| Audio/imagen OCR/ASR | Captura | Procesa **transitoriamente** | Persistencia, logs, mapping |
| Metadatos | Mínimos | `entity_type`, `entity_id`, `version`, `size`, timestamps | Título, texto, nombre, documento |

```mermaid
flowchart LR
    A[Dispositivo: texto en RAM] --> B[Cifrado ZK: MK + AES-256-GCM]
    B --> C[Nube: blobs cifrados]
    C --> D[Dispositivo: descifrado en RAM]
    A --> E[Filtro PII local]
    E -->|Texto seudonimizado| F[Gateway server-AI]
    F --> G[TEE / LLM / RAG]
    G -->|Respuesta seudonimizada| H[Rehidratación local]
    H --> A
    I[Media OCR/ASR] -->|Consentimiento + TTL| J[Pipeline media transitoria]
    J -->|Texto| E
    C -.->|El servidor no puede descifrar| C
    F -.->|Sin mapping persistente| F
    J -.->|Sin persistencia ni logs| J
```

### 2.4 Modelo v2 sincronizable y enmienda al ADR 0017

Se sincronizan como blobs cifrados independientes:

- `Patient`
- `Encounter`
- `Note`
- `NoteFragment`
- `Template`
- `TemplateAnchor`

No se sincronizan:

- `Embedding` (regenerable; PWA usa server-side).
- `NoteFieldValue` como entidad separada: puede ir dentro del blob de `Note` o como blob propio si el tamaño lo exige. Decisión inicial: **dentro del blob de `Note`**.
- `UserAnchor`: si se sincroniza, va cifrado; si no, se queda local.

**Enmienda a ADR 0017 §2.2:** `Patient` ya no es “nunca sincronizado”. Se sincroniza como blob cifrado y el servidor solo ve un UUID opaco. La búsqueda por nombre/documento sigue siendo **solo cliente**. El `patient_id` de `Note` sigue siendo `NOT NULL`; la PWA descarga el `Patient` cifrado para poder mostrar contexto y aplicar el filtro PII.

**Enmienda a ADR 0017 §2.13:** con sync/PWA existe retención remota de **blobs cifrados** y tombstones; no existe retención remota de texto plano. El usuario controla el borrado y la retención se limita a lo necesario para sync y recuperación.

Reglas:

- IDs UUIDv7 globales.
- `version` monotónica por entidad.
- `updated_at` y `deleted_at` para sync y tombstones.
- Borrado en cascada lógico en cliente; tombstones para propagar.
- `Patient` se cifra con la misma jerarquía que el resto; no hay campos de paciente legibles en servidor.

### 2.5 Formato de blob y AAD

Tabla lógica en servidor:

```sql
encrypted_entities (
  user_id       uuid not null,
  entity_type   text not null,      -- patient|encounter|note|fragment|template|anchor
  entity_id     uuid not null,
  version       bigint not null,
  key_version   integer not null,
  ciphertext    bytea not null,
  iv            bytea not null,     -- 12 bytes
  auth_tag      bytea not null,     -- 16 bytes
  size_bytes    integer not null,
  updated_at    timestamptz not null,
  deleted_at    timestamptz,
  primary key (user_id, entity_type, entity_id)
);
```

Contrato del blob:

```json
{
  "entity_type": "note",
  "entity_id": "018f...",
  "version": 7,
  "key_version": 1,
  "iv": "base64-12-bytes",
  "ciphertext": "base64",
  "auth_tag": "base64-16-bytes",
  "size_bytes": 1234,
  "updated_at": "2026-12-05T12:00:00Z",
  "deleted_at": null
}
```

AAD canónica:

```text
user_id | entity_type | entity_id | version | key_version
```

Se codifica en UTF-8 con los IDs en formato UUID canónico y los enteros en decimal, sin espacios. La AAD impide mover un blob entre usuarios, entidades, versiones o claves.

Reglas:

- Sin título ni texto en claro.
- El payload descifrado contiene los campos clínicos y se serializa de forma canónica antes de cifrar.
- `size_bytes` se usa para cuotas y diagnóstico; opcionalmente se aplica padding en una versión futura para reducir fuga por tamaño.
- El servidor no indexa el contenido; no hay búsqueda server-side.

### 2.6 Jerarquía de claves

```text
password + salt
      │
      ▼
   Argon2id
      │
      ▼
     KEK ──envuelve──► MK (256 bits, aleatoria)
                         │
                         ├──envuelta por recovery key
                         │
                         └──HKDF-SHA256(MK, entity_type || 0x00 || entity_id)
                                      │
                                      ▼
                                 entity_key
                                      │
                                      ▼
                         AES-256-GCM(entity_key, IV, AAD)
```

Parámetros de referencia:

| Parámetro | Valor inicial |
|---|---|
| KDF | Argon2id v=19, m=64 MiB, t=3, p=1 |
| Salt | 16 bytes aleatorios por usuario |
| Salida KEK | 32 bytes |
| MK | 32 bytes aleatorios (CSPRNG) |
| HKDF | SHA-256, salt = `user_id`, info = `entity_type \|\| 0x00 \|\| entity_id` |
| Cifra | AES-256-GCM |
| IV | 96 bits aleatorios por escritura |
| Tag | 128 bits |
| `key_version` | Entero; empieza en 1 |

Los parámetros se calibran a ~250–500 ms en un dispositivo de gama media y se versionan. En web, si Argon2id no cumple latencia en Safari, se permite PBKDF2-HMAC-SHA256 con ≥600.000 iteraciones como fallback **documentado y versionado**; nunca se baja la seguridad silenciosamente.

El servidor almacena:

- `salt` y parámetros KDF versionados.
- `wrapped_mk_kek` (MK cifrada con KEK).
- `wrapped_mk_recovery` (MK cifrada con recovery key).
- `key_version` y metadatos de rotación.

El servidor **no** almacena MK, KEK, recovery key ni claves de entidad en claro.

### 2.7 Recuperación y rotación

- **Frase de recuperación:** 256 bits de entropía codificados en **24 palabras** con checksum (BIP39, wordlist española; se puede ofrecer inglés como alternativa).
- La recovery key envuelve MK; el servidor solo guarda el blob envuelto.
- En un dispositivo nuevo: descargar `wrapped_mk_recovery`, pedir la frase, desenvolver MK y verificar con un blob conocido.
- **Cambio de contraseña:** se re-envuelve MK con la nueva KEK. No se recifran todas las entidades.
- **Rotación de MK:** `key_version` permite convivencia; las entidades se recifran de forma perezosa o por lotes. Los blobs antiguos siguen accesibles durante la ventana definida.
- **Revocación:** logout global, revocación de refresh tokens y revocación de dispositivos.
- **Rate limit y auditoría** de intentos de recuperación.
- Si el usuario pierde la contraseña **y** la frase, los datos son irrecuperables. Se documenta en onboarding (#36).

**Enmienda a ADR 0005 §2.4.1:** en Android/iOS sin sync se mantiene la recuperación solo por backup `.mnx`. Con sync/PWA, el servidor almacena blobs cifrados y la MK envuelta; el usuario puede recuperar con su contraseña o frase. El servidor no puede descifrar sin ellas.

### 2.8 Protocolo de sincronización

- **PWA:** sync obligatoria; la nube es la fuente de verdad.
- **Android/iOS:** sync opt-in; la BD local sigue siendo la fuente de verdad cuando no hay sync.
- **Outbox local** para cambios pendientes.
- **Pull por cursor** con paginación.
- **Concurrencia optimista:** `base_version` / `If-Match`; `409` si el servidor tiene una versión más nueva.
- **Conflictos:** se resuelven en cliente. Política inicial:
  - Campos estructurados: merge por campo si no hay solape; si hay solape, conflicto explícito.
  - Fragmentos: conservar ambos y pedir al usuario que resuelva.
  - Borrado vs edición: gana el tombstone si es más reciente; se avisa al usuario.
- **Tombstones:** `deleted_at` en el blob; purga física tras la retención acordada.
- **Migración:** Android/iOS migran datos locales v2 a blobs cifrados de forma reanudable. La PWA no migra datos locales; descarga blobs.
- **Cuotas:** almacenamiento por usuario/plan (#253) y tráfico de sync; sin bloquear el trabajo local.

### 2.9 PWA y almacenamiento web

- Safari iOS puede expulsar el almacenamiento tras ~7 días de inactividad; `navigator.storage.persist()` es solo best-effort.
- La caché web es **descartable**: IndexedDB/OPFS con blobs cifrados, nunca texto plano.
- Service worker solo para app shell; **nunca** cachea respuestas de API con PHI.
- Búsqueda: descargar blobs y descifrar en RAM; no se persiste un índice en texto plano. Si el volumen crece, se evaluará un índice cifrado en #250.
- `localStorage` prohibido para PHI y tokens.
- Logout borra caché, claves de sesión y estado en memoria.
- La PWA muestra claramente que el contenido clínico requiere nube y que el almacenamiento local puede perderse.

### 2.10 Sesión web

- Refresh token en cookie `HttpOnly`, `Secure`, `SameSite=Lax` (o `Strict` si el flujo lo permite).
- Access token solo en memoria.
- CSRF con double-submit token o token ligado a sesión.
- CORS con allowlist del origen PWA y `credentials: include`.
- Rotación de refresh y detección de reuso.
- Logout, logout global y listado de sesiones/dispositivos.
- Timeout por inactividad configurable.
- Sin tokens en `localStorage`, IndexedDB ni CacheStorage.

### 2.11 Media transitoria para OCR/ASR de PWA

**Enmienda a ADR 0019 §2.4:** la IA de servidor de **texto** sigue sin recibir imágenes, audio ni PDFs. Se añade un flujo separado de **ingesta de media** para PWA:

- Formatos de audio: WAV, MP3, M4A, MP4, OGG, OGA, Opus, WebM, FLAC, AAC.
- Safari iOS suele producir `MP4/AAC`; Chrome `WebM/Opus`.
- Detección por magic bytes/ffprobe, no solo por extensión/MIME.
- Transcodificación a WAV 16 kHz mono con ffmpeg; límites de duración/tamaño.
- OCR de imágenes con `bbox` normalizado, página y confianza.
- Consentimiento explícito y separado para enviar media con PHI.
- TTL corto (≤ 15 minutos) y borrado al recuperar o expirar.
- Sin mapping persistente, sin logs de transcripción/OCR, sin artefactos en S3 tras el job.
- El servidor devuelve el texto al cliente; el cliente aplica el filtro PII (#210) antes de enviar texto a RAG.
- Si el usuario no consiente, la PWA no ofrece OCR/ASR.

### 2.12 iOS nativo interno

- Target iOS generado con Flutter; misma base de código.
- Matriz de compatibilidad de plugins: ML Kit, `sherpa_onnx`, `sqlite3mc`, `record`, `file_picker`, `flutter_secure_storage`.
- Keychain para DEK/tokens; protección de archivos.
- `Info.plist` con permisos de micrófono, cámara, fotos y archivos.
- Compilación en CI con `macos-latest` y `flutter build ios --release --no-codesign`.
- Empaquetado de `Payload/Runner.app` en `.ipa` sin firmar; artifact y `sha256`.
- Sideloading con Sideloadly/AltServer y Apple ID gratuito: caducidad 7 días, máximo 3 apps, sin push remoto ni hot reload en release.
- Solo uso interno hasta pagar Apple Developer; después TestFlight/App Store.

### 2.13 Borrado, retención y crypto-shredding

- **Borrado de cuenta:** elimina blobs, tombstones, `wrapped_mk_kek`, `wrapped_mk_recovery`, sesiones, caché web, DLC y datos locales.
- **Crypto-shredding:** destruir DEK local, MK y claves de sesión; los blobs sin clave son inútiles.
- **Retención de tombstones:** mínimo necesario para sync; luego purga física.
- **Backups:** incluyen blobs cifrados y metadatos; nunca MK/KEK/recovery en claro.
- **PWA:** logout/wipe borra IndexedDB/OPFS/CacheStorage y claves de sesión.

### 2.14 Minimización de metadatos

El servidor ve:

- `user_id`, `entity_type`, `entity_id`, `version`, `key_version`, `size_bytes`, `updated_at`, `deleted_at`.

No ve:

- Título, texto, nombre, documento, teléfono, dirección, email, plantilla, especialidad, diagnóstico.

Riesgos residuales:

- Timestamps y tamaños pueden filtrar actividad. Se documentan; se evaluará padding/bucketización en #250/#253.
- La correlación entre entidades por `user_id` es inevitable para sync; no se expone a terceros.

### 2.15 Seguridad y threat model

Se amplía el threat model de #139 con:

- XSS/CSP/service worker/IndexedDB en PWA.
- CSRF y robo de refresh token.
- Blob swapping, AAD y `key_version`.
- IDOR entre usuarios.
- Uploads de media maliciosos, ffmpeg y SSRF.
- KDF DoS/downgrade.
- Metadata leakage.
- Prompt injection en RAG.
- Borrado mal propagado y duplicación en sync.

Controles:

- TLS, CSP/HSTS, `no-store`, CORS allowlist.
- Cifrado ZK + AEAD.
- Rate limit y cuotas.
- Tests de fuga y red-team PII.
- Auditoría de metadatos, sin texto.
- Kill switch de server-AI.

### 2.16 Privacidad y legal

- La política debe describir **tres flujos**: nube ZK, server-AI de texto seudonimizado y media transitoria.
- No se puede afirmar “cero PII en servidor” sin matices.
- La seudonimización es una reducción de riesgo, no anonimización matemática; la DPIA debe declarar el riesgo residual.
- Consentimiento explícito, separado y revocable para server-AI y media.
- Data Safety de Play, PWA y App Store debe declarar: blobs cifrados, texto seudonimizado, media transitoria, retención y borrado.
- Revisión legal antes de beta PWA y antes de producción.

---

## 3. Consecuencias

**Positivas:**

- La PWA puede funcionar sin IA local y sin perder datos por expulsión de storage.
- El servidor no puede leer pacientes, notas, fragmentos, plantillas ni anclas.
- Android/iOS conservan local-first y pueden sincronizar de forma opt-in.
- La misma jerarquía de claves sirve para PWA, Android e iOS.
- La separación TEE/ZK evita promesas de seguridad incorrectas.

**Negativas / trade-offs:**

- La PWA depende de red para el contenido clínico.
- El sync añade complejidad (conflictos, tombstones, migración).
- Hay doble cifrado: DEK local + MK de nube.
- La búsqueda en PWA exige descargar y descifrar blobs; puede ser lenta con muchos datos.
- La media transitoria sigue exponiendo PHI al servidor durante el procesamiento; se mitiga con consentimiento, TTL y no persistencia.
- La recuperación depende de una frase que el usuario debe guardar; si la pierde, no hay recuperación.

---

## 4. Alternativas consideradas

1. **PWA solo local:** rechazada; Safari expulsa el almacenamiento y no hay IA local.
2. **No sincronizar `Patient`:** rechazada; `Note.patient_id` es `NOT NULL` y la PWA perdería contexto y filtro PII.
3. **Mapping en servidor:** rechazado; permite reidentificación y contradice el principio de mapping local.
4. **Enviar media sin consentimiento:** rechazado; PHI innecesaria y riesgo legal.
5. **TEE como sustituto de ZK:** rechazado; TEE protege procesamiento, no almacenamiento.
6. **DLC en PWA:** rechazado; la PWA no ejecuta IA local.
7. **Cifrar todo el modelo en un solo blob:** rechazado; impide sync incremental y resolución de conflictos.

---

## 5. Preguntas abiertas

1. ¿La política de conflicto inicial (merge por campo + “conservar ambos” en fragmentos) es suficiente para beta?
2. ¿Se aplicará padding/bucketización de tamaños en beta o se pospone?
3. ¿Se sincronizarán `UserAnchor` y plantillas personalizadas en beta o solo notas/pacientes?
4. ¿Qué rendimiento de búsqueda en PWA se considera aceptable con 1.000 notas?
5. ¿La base legal será consentimiento explícito o interés legítimo? (revisión legal)
6. ¿Se ofrecerá Argon2id WASM o PBKDF2 en Safari si la latencia no cumple?

---

## 6. Referencias

- [ADR 0003](0003-anonimizacion-tres-puertas.md) — anonimización en tres puertas.
- [ADR 0005](0005-local-first-cifrado.md) — local-first; §2.1 matizada.
- [ADR 0007](0007-telemetria-pii-free.md) — telemetría PII-free.
- [ADR 0008](0008-recorte-backend-mvp.md) — activación de IA de servidor; §2.3 ampliada.
- [ADR 0009](0009-eleccion-bd-local-cifrada.md) — SQLCipher y Keystore.
- [ADR 0014](0014-tls-trust-store.md) — TLS y pinning.
- [ADR 0017](0017-modelo-v2-paciente-fragmento-ancla.md) — modelo local v2; §2.2 amendada.
- [ADR 0019](0019-ia-servidor-seudonimizada-tee-cuotas.md) — IA de servidor; §2.4 amendada.
- [ADR 0020](0020-rag-clinico-licencias-dlc.md) — RAG y DLC.
- Issues: #247, #248, #249, #250, #251, #252, #253, #254, #255, #256, #257, #136, #139, #142, #167.
