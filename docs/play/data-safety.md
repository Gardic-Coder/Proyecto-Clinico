# Data Safety (Google Play), Privacidad PWA y App Store Privacy (#38)

> Documento maestro de declaraciones de privacidad para Google Play Data Safety, PWA y Apple App Store. Coherente con [`apps/api/internal/httpapi/privacy.html`](../../apps/api/internal/httpapi/privacy.html), [ADR 0018](../adr/0018-pwa-ios-nube-zero-knowledge.md), [ADR 0019](../adr/0019-ia-servidor-seudonimizada-tee-cuotas.md) y [`docs/product/monetization-light-plus-offline-plus.md`](../product/monetization-light-plus-offline-plus.md).
>
> **Regla de veracidad:** nunca declarar "cero PII en servidor" mientras exista IA de servidor o media transitoria opt-in.

---

## 1. URL pública de Política de Privacidad y Eliminación de Cuenta
- **Política de privacidad publicada (preprod/producción):** `https://mednexo-api.gardic-coder.dev/privacy` (servida por `apps/api/internal/httpapi/privacy.html` y enlazada desde la app y la ficha de Play).
- **Eliminación de cuenta y datos:** en la app (*Ajustes → Cuenta → Eliminar cuenta* + `DELETE /v1/me`) y borrado total local (`UserDataWipeService`).

---

## 2. Declaración Google Play — Data Safety Form

| Categoría Play | Tipo de dato | Recopilado | Compartido con 3os | Opcional | Finalidad y salvaguardas |
|---|---|---|---|---|---|
| **Información personal** | Dirección de correo electrónico (incluye **cuenta de Google: email** si usa OAuth) | Sí | No (solo identidad de cuenta) | No (para cuenta) | Autenticación, gestión de sesiones y recuperación de cuenta. |
| **Información personal** | ID de usuario | Sí | No | No | Gestión de cuenta, cuotas y blobs cifrados ZK. |
| **Salud y forma física / Archivos** | **Texto clínico seudonimizado** (solo si el usuario activa IA de servidor opt-in) | Sí (efímero, sin almacenamiento) | Solo proveedor TEE/ZDR verificado (sin retención ni entrenamiento) | **Sí (opt-in revocable)** | Mapeo semántico y consulta RAG; mapping reversible solo en RAM del dispositivo. |
| **Fotos, vídeos y audio** | **Media transitoria** (fotos/audio para OCR/ASR remoto o PWA) | Sí (efímero, TTL ≤ 1 hora) | No | **Sí (opt-in revocable)** | Extracción de texto; borrado inmediato al terminar el trabajo (máx. 1 h). |
| **Archivos y documentos** | **Blobs cifrados Zero-Knowledge** (sync opt-in en Android/iOS; obligatorio en PWA) | Sí (cifrado E2E; ilegible para el servidor) | No | Sí en nativo / No en PWA | Respaldo y sincronización multi-dispositivo; las claves nunca salen del cliente. |
| **Información financiera** | Historial de compras (Plus / Offline Plus) | Sí (recibo de tienda sin PHI) | Procesado por Google Play Billing / App Store | Sí | Desbloqueo de suscripción Plus o pago único DLC Offline Plus. |
| **Rendimiento y diagnóstico** | Métricas técnicas agregadas y errores sanitizados (sin texto libre ni PHI) | Sí | No | **Sí (opt-in separado)** | Estabilidad, telemetría beta PII-free y diagnóstico (retención 90/60 días). |

### Prácticas de seguridad declaradas en Play Console
- **Datos cifrados en tránsito:** Sí (HTTPS/TLS 1.2+ obligatorio, allowlist de host y pinning SPKI en nativo).
- **Datos cifrados en reposo:** Sí (SQLCipher AES-256 local en nativo; blobs AES-256-GCM Zero-Knowledge en nube).
- **El usuario puede solicitar la eliminación de datos:** Sí (`DELETE /v1/me` elimina cuenta, sesiones, blobs y anonimiza auditoría).
- **Descarga de paquetes DLC:** paquetes ONNX/RAG verificados por SHA-256 y descargados bajo demanda solo en Android/iOS nativo.

---

## 3. Paridad PWA Privacy y Apple App Store Privacy Labels

| Plataforma | Diferencias clave declaradas |
|---|---|
| **Android (Google Play)** | Local-first SQLCipher; sync ZK opt-in; IA servidor opt-in; compras Plus y Offline Plus (DLC). |
| **iOS (App Store / Sideloading)** | Local-first SQLCipher + Keychain; sync ZK opt-in; IA servidor opt-in; compras Plus y Offline Plus (cuando aplique App Store). |
| **Web / PWA (Chrome / Safari iOS)** | Nube cifrada ZK **obligatoria** (eviction Safari iOS ~7 días); caché cifrada descartable (cero PHI en `CacheStorage`/`localStorage`); IA y media por servidor con consentimiento; **sin Offline Plus (DLC)**. |

---

## 4. Registro de revisión legal previa a lanzamiento público

| Revisión | Alcance | Estado | Responsable / Fecha |
|---|---|---|---|
| Revisión interna de coherencia técnica | `privacy.html` vs flujo real, ADR 0018/0019/0021, Data Safety | Completada (`test_play_privacy_coherence.py`) | Ingeniería · 2026-12-23 |
| Revisión legal externa (RGPD / LOPDGDD / normativa sanitaria) | Base legal de seudonimización, subencargados TEE/ZDR y aviso de no-dispositivo médico | **Pendiente de firma legal antes de apertura pública / beta PWA** | Asesoría legal · Por completar |
