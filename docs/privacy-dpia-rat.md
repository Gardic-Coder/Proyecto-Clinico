# DPIA y Registro de Actividades de Tratamiento (RAT) — MedNexo (#136)

- **Estado:** Borrador técnico completo (pendiente revisión legal externa antes de publicación en tiendas y beta PWA)
- **Fecha:** 2026-12-07
- **Referencias:** [ADR 0003](adr/0003-anonimizacion-tres-puertas.md), [ADR 0007](adr/0007-telemetria-pii-free.md), [ADR 0008](adr/0008-recorte-backend-mvp.md), [ADR 0018](adr/0018-pwa-ios-nube-zero-knowledge.md), [ADR 0019](adr/0019-ia-servidor-seudonimizada-tee-cuotas.md), [ADR 0021](adr/0021-mlkit-entity-extraction-pii.md), [`privacy.html`](../apps/api/internal/httpapi/privacy.html), [`telemetry-policy.md`](telemetry-policy.md).

---

## 1. Descripción sistemática de los flujos de tratamiento

MedNexo opera en **Android**, **iOS** y **PWA (Safari/Chrome)** con tres flujos claramente separados:

1. **Almacenamiento local-first (Android/iOS):** base SQLCipher v4 con clave en Keystore/Keychain. Sin opt-in de nube ni IA de servidor, ningún dato clínico abandona el dispositivo.
2. **Nube cifrada Zero-Knowledge (Sync y PWA):** el cliente cifra `Patient`, `Encounter`, `Note`, `NoteFragment`, `Template` y `TemplateAnchor` con AES-256-GCM y clave derivada en el cliente antes de sincronizar. El servidor almacena únicamente blobs opacos sin capacidad de lectura ni indexación. En PWA (Safari/Chrome), ante la política de expulsión de almacenamiento (~7 días en Safari), la nube cifrada actúa como almacenamiento duradero y la caché local es cifrada y descartable (sin PHI en service worker).
3. **IA de servidor seudonimizada y media transitoria (Opt-in explícito, separado y revocable):**
   - **Texto seudonimizado:** `Dispositivo → PiiFilter determinista (#210) → tokens canónicos ([PACIENTE_1], [DOC_1], ...) → HTTPS/TLS → Gateway PII fail-closed (#229) → inferencia propia o proveedor externo con TEE/ZDR → respuesta seudonimizada → rehidratación en RAM del cliente`. El mapping reversible vive únicamente en RAM del cliente.
   - **Media transitoria (OCR/ASR remoto / PWA):** imágenes o audio enviados solo con consentimiento específico para procesamiento efímero; purga al completar el trabajo y TTL duro máximo de 1 hora (#134).

> **Calificación jurídica del saneamiento:** el filtro determinista (#210) y el gateway (#229) producen **datos seudonimizados**, no anonimización matemática irreversible. Existe un riesgo residual de reidentificación por combinación de cuasi-identificadores clínicos raros.

---

## 2. Evaluación de riesgos y medidas de mitigación (DPIA)

| Riesgo | Probabilidad / Impacto | Medidas técnicas y organizativas aplicadas | Riesgo residual |
|---|---|---|---|
| **Fuga de PII cruda hacia el servidor de IA** | Media / Alto | Filtro PII determinista de 2 capas en cliente (#210) + verificación fail-closed en gateway servidor (`400 pii_detected`, #229) + prohibición de PII en logs/errores. | Bajo |
| **Compromiso o filtración del mapping reversible** | Baja / Crítico | El mapping vive **solo en RAM del cliente**; el servidor no persiste mapping. Si existiera un mapping efímero de petición (`EphemeralMappingStore`), es RAM-only, se descarta al terminar, redacta `String()`/`LogValue()` y audita cada lectura (#229). Para compatibilidad legacy de jobs (#134): AES-256-GCM con `AAD = job_id + key_version`, auditoría y purga explícita. | Muy bajo |
| **Acceso indebido a blobs sincronizados en servidor** | Baja / Alto | Cifrado Zero-Knowledge en cliente (`Patient`, `Encounter`, `Note`, `NoteFragment`, `Template`, `TemplateAnchor`); el servidor nunca recibe claves en claro. | Muy bajo |
| **Persistencia indeseada de media transitoria (OCR/ASR)** | Media / Alto | Purga explícita de `job_mappings`, `deid_events`, `jobs` y objetos en blob store con TTL ≤ 1 h (#134); borrado inmediato con `DELETE /v1/jobs/{id}` y `DELETE /v1/me`. | Bajo |
| **Expulsión o caché indebida en PWA (Safari/Chrome)** | Media / Medio | Sin PHI en CacheStorage ni service worker; exportación PDF/DOCX generada en memoria en cliente (`Blob` + `revokeObjectURL`); respaldo en nube cifrada ZK. | Bajo |
| **Retención por proveedor LLM externo** | Baja / Alto | Solo proveedores con TEE y contrato Zero Data Retention (ZDR); kill switch de servidor (`SERVER_AI_ENABLED=false` por defecto en MVP). | Bajo |

---

## 3. Registro de Actividades de Tratamiento (RAT)

| Actividad | Finalidad | Categorías de datos | Base legal | Destinatarios / Transferencias | Plazo de retención |
|---|---|---|---|---|---|
| Gestión de cuentas | Autenticación, recuperación y seguridad de sesión | Email, hash Argon2id / ID OAuth, IP hasheada con HMAC en auditoría | Ejecución del contrato / servicio | Infraestructura propia MedNexo (Postgres) | Vida de la cuenta; borrado con `DELETE /v1/me` |
| Sincronización Zero-Knowledge | Respaldo y continuidad multidispositivo / PWA | Blobs cifrados opacos (sin acceso al contenido clínico en claro) | Ejecución del servicio / consentimiento | Infraestructura propia MedNexo | Hasta eliminación por usuario o `DELETE /v1/me` |
| IA de servidor seudonimizada | Estructuración y asistencia clínica bajo demanda | Texto clínico seudonimizado con tokens opacos (sin mapping) | Consentimiento explícito, separado y revocable | Servidor propio MedNexo o proveedor externo TEE/ZDR | Cero persistencia (solo RAM en tránsito) |
| Media transitoria OCR/ASR | Extracción de texto de documentos/dictado | Imágenes/audio temporales del trabajo activo | Consentimiento explícito, separado y revocable | Servicio interno `services/ai` (stateless) | Al finalizar el job; TTL duro ≤ 1 hora |
| Telemetría técnica | Métricas agregadas de uso sin texto libre | Eventos de catálogo cerrado (ADR 0007) | Consentimiento opt-in independiente | Infraestructura propia MedNexo | 90 días (purga programada) |
| Reportes de errores | Diagnóstico de estabilidad | Código de error y stack trace sanitizado sin PHI | Consentimiento opt-in independiente | Infraestructura propia MedNexo | 60 días (purga programada) |

---

## 4. Checklist de coherencia código ↔ política ↔ ADRs

- [x] `apps/api/internal/httpapi/privacy.html` elimina la afirmación global «Cero PII Clínica en Servidor» y describe los tres flujos (local-first, nube ZK, IA seudonimizada + media transitoria).
- [x] `privacy.html` declara explícitamente la naturaleza de seudonimización (no anonimización matemática) y el comportamiento de PWA/Safari.
- [x] Coherente con ADR 0003, ADR 0007, ADR 0008, ADR 0018, ADR 0019 y ADR 0021.
- [x] Gateway fail-closed (#229) y hardening de auditoría/purga (#134) implementados y probados.
- [ ] **Gate previo a publicación:** validación por asesoría legal externa (GDPR/LOPD/HIPAA según jurisdicción objetivo) antes de publicar en Google Play / App Store / beta PWA abierta.
