# ADR 0019 — IA de servidor seudonimizada, TEE y cuotas

- **Estado:** Aceptado (con revisión de privacidad interna; revisión legal externa pendiente antes de producción)
- **Fecha:** 2026-12-05
- **Issue:** [#199](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/199)
- **Supersede:** [ADR 0005](0005-local-first-cifrado.md) §2.1 en lo relativo a “cero texto clínico en servidor”; [ADR 0008](0008-recorte-backend-mvp.md) §2.3 se actualiza como protocolo de activación por fases.
- **Amendado por:** [ADR 0018](0018-pwa-ios-nube-zero-knowledge.md) §2.11 (media transitoria para OCR/ASR de PWA) y [ADR 0021](0021-mlkit-entity-extraction-pii.md) (filtro PII local de 2 capas deterministas en lugar de 3; sin ML Kit Entity Extraction).
- **Contrato de tokens:** [`packages/contracts/schemas/pii-tokens.v1.schema.json`](../../packages/contracts/schemas/pii-tokens.v1.schema.json).
- **Relacionado:** [ADR 0003](0003-anonimizacion-tres-puertas.md), [ADR 0007](0007-telemetria-pii-free.md), [ADR 0014](0014-tls-trust-store.md), [ADR 0017](0017-modelo-v2-paciente-fragmento-ancla.md), [ADR 0018](0018-pwa-ios-nube-zero-knowledge.md) (PWA/ZK), [ADR 0020](0020-rag-clinico-licencias-dlc.md), [ADR 0021](0021-mlkit-entity-extraction-pii.md).
- **Desbloquea:** #210, #227, #229, #231, #232, #136, #142.

---

## 1. Contexto

El [ADR 0005](0005-local-first-cifrado.md) adoptó un pivote local-first estricto: el servidor no recibe ni almacena texto clínico. El [ADR 0008](0008-recorte-backend-mvp.md) dejó la IA de servidor “dormida” detrás de `SERVER_AI_ENABLED=false`.

El nuevo alcance del producto introduce:

- **Plan Base** con una cuota diaria limitada de IA de servidor.
- **Plan Plus** con IA de servidor y RAG clínico.
- **Offline Plus** con DLC local (embeddings + RAG ligero).
- **TEE** para consultas a proveedores externos como OpenRouter.
- **Seudonimización obligatoria** de todo texto que salga del dispositivo.

Esto cambia la postura de privacidad: ya no se puede afirmar “cero texto clínico en servidor” sin matices. La nueva garantía es:

> **El servidor nunca recibe PII identificable sin seudonimizar. El mapping reversible permanece siempre en el dispositivo. Los proveedores externos solo reciben texto seudonimizado y solo si ofrecen TEE/ZDR.**

---

## 2. Decisión

### 2.1 Principios

1. **Local-first:** la app sigue siendo útil sin red y sin IA de servidor.
2. **Opt-in:** la IA de servidor se activa con consentimiento explícito, separado de la telemetría.
3. **Seudonimización:** todo texto que sale del dispositivo se tokeniza localmente.
4. **Mapping local:** el mapping token → valor original nunca sale del dispositivo.
5. **TEE para terceros:** solo se llama a un proveedor externo si ofrece TEE/ZDR verificable.
6. **Servidor propio:** la inferencia en infraestructura propia de MedNexo no requiere TEE, pero sí seudonimización y no retención.
7. **Fail-closed:** si el filtro PII falla, no se envía nada.
8. **Sin retención:** no se almacenan prompts ni respuestas; solo métricas agregadas sin texto.
9. **Kill switch:** la IA de servidor se puede desactivar sin publicar una nueva app.
10. **Fallback local:** sin red, sin TEE o sin cuota, la app usa heurístico/DLC local.

### 2.2 Flujo de datos

```mermaid
flowchart LR
    A[App: texto, dictado o documento] --> B[Filtro PII local 2 capas - ADR 0021]
    B -->|Texto seudonimizado| C[HTTPS/TLS]
    C --> D[API MedNexo]
    D --> E{¿PII detectada en servidor?}
    E -->|Sí| F[400 pii_detected / no log]
    E -->|No| G{¿Modelo local de servidor?}
    G -->|Sí| H[Inferencia en infraestructura MedNexo]
    G -->|No| I{¿Proveedor externo con TEE?}
    I -->|Sí| J[OpenRouter TEE + ZDR]
    I -->|No| K[No se llama al proveedor]
    H --> L[Respuesta seudonimizada]
    J --> L
    K --> M[Fallback: DLC local o error accionable]
    L --> N[App: reidentificación local]
    N --> O[Nota/libreta]
```

**Aclaración clave:** el TEE solo es obligatorio para **proveedores externos**. Las consultas al servidor propio de MedNexo viajan seudonimizadas y por TLS; no necesitan TEE porque no salen de la infraestructura del responsable. Si el servidor propio no puede resolver la consulta y no hay proveedor externo con TEE, la consulta se queda en el DLC local o se devuelve un error accionable.

### 2.3 Contrato de seudonimización

#### Tokens canónicos

Fuente única de verdad: [`packages/contracts/schemas/pii-tokens.v1.schema.json`](../../packages/contracts/schemas/pii-tokens.v1.schema.json) (compartido por `apps/mobile`, `apps/api` y `services/ai`).

| Categoría | Token | Ejemplo |
|---|---|---|
| Persona (paciente o profesional) | `[PACIENTE_1]` | “Paciente [PACIENTE_1] refiere…” |
| Documento / Cédula / RIF / HC | `[DOC_1]` | “[DOC_1]” |
| Teléfono | `[TEL_1]` | “[TEL_1]” |
| Correo | `[EMAIL_1]` | “[EMAIL_1]” |
| Dirección / Lugar | `[DIRECCION_1]` | “[DIRECCION_1]” |
| Fecha exacta | `[FECHA_1]` | “[FECHA_1]” |
| Organización / Centro | `[ORG_1]` | “[ORG_1]” |

Formato canónico: `\[(PACIENTE|DOC|TEL|EMAIL|DIRECCION|FECHA|ORG)_[1-9][0-9]*\]` (y `[REDACTED_<LABEL>]` como fallback de segunda pasada en servidor).

Reglas:

1. **Determinismo por petición:** la misma entidad recibe el mismo token dentro de una petición.
2. **Sufijo incremental numérico:** `1`, `2`, `3`… por categoría.
3. **No reutilización entre peticiones:** los tokens pueden cambiar entre peticiones para reducir correlación.
4. **Opacidad:** el servidor trata los tokens como cadenas opacas; no intenta reidentificarlos.
5. **Contenido clínico intacto:** no se tokenizan diagnósticos, medicación, dosis, signos vitales ni valores de laboratorio; solo identificadores.
6. **Fechas:** se tokenizan fechas exactas; las edades o rangos pueden conservarse si no identifican.
7. **Plantillas:** las etiquetas/descripciones de la plantilla también pasan por el filtro antes de enviarse.

#### Mapping local

- Estructura: `{ "token": "valor original" }`.
- **Solo en RAM** (`PiiRedaction.mapping`, alineado con [ADR 0018](0018-pwa-ios-nube-zero-knowledge.md) y [`docs/pii-filter.md`](../pii-filter.md)): nunca se persiste en disco ni en caché estática; se descarta al completar la petición o cerrar la sesión.
- Nunca se registra en logs, telemetría, errores ni backups de sesión.
- Nunca se envía al servidor ni a proveedores externos.

### 2.4 Qué se envía y qué nunca se envía

| Se envía | Nunca se envía |
|---|---|
| Texto seudonimizado. | Texto original con PII. |
| Esquema de plantilla: `field_key`, `label`, `description`, `type`, `unit`, `options`. | Nombres, cédulas, teléfonos, direcciones, emails de pacientes. |
| Tipo de tarea (`mapping`, `qa`, `embedding`). | Imágenes, audio, PDFs originales *(salvo excepción de media transitoria en PWA con consentimiento explícito, ver [ADR 0018](0018-pwa-ios-nube-zero-knowledge.md) §2.11)*. |
| Idioma y pistas de modelo. | IDs locales de notas, pacientes o dispositivos. |
| `request_id` efímero. | Mapping token → valor original. |
| Métricas de uso sin texto. | Base de datos local, backups o claves. |

El esquema de plantilla también se filtra: si una etiqueta contiene un nombre de paciente, se tokeniza o se rechaza.

### 2.5 Gateway de servidor y fail-closed

La API de MedNexo actúa como gateway:

1. Autentica al usuario y aplica rate limit/cuota.
2. Re-ejecuta un detector de PII (regex + NER ligero) sobre el texto recibido.
3. Si detecta PII evidente o tokens malformados, responde `400 pii_detected` y **no registra el cuerpo**.
4. Si el texto es válido, decide entre inferencia local de servidor o proveedor externo.
5. Devuelve la respuesta seudonimizada; no la almacena.
6. Registra solo metadatos: `user_id`, `task`, `model`, `tokens_in/out`, `latency_ms`, `cost`, `status`, `request_id`.

### 2.6 Proveedores externos y TEE

Requisitos mínimos para llamar a un proveedor externo:

- Endpoint con **TEE** verificable.
- `allow_fallbacks: false`.
- `data_collection: deny`.
- **Zero Data Retention (ZDR)** contractual y técnico.
- Allowlist de proveedores y modelos.
- Verificación de atestación/terms y registro de la evidencia.
- Sin logs de prompt/respuesta por parte del proveedor.
- Sin entrenamiento con los datos enviados.

Si un proveedor no cumple TEE/ZDR:

- **No se llama.**
- La consulta se resuelve con el modelo local del servidor, si existe.
- Si no existe, se resuelve con el DLC local o se devuelve un error accionable.
- Nunca se hace fallback a un proveedor externo sin TEE.

### 2.7 Inferencia en servidor propio

> **TEE ≠ Zero-Knowledge.** El TEE protege el procesamiento de IA; el cifrado Zero-Knowledge protege el almacenamiento en nube. El modelo de blobs cifrados, claves y sincronización se define en el [ADR 0018](0018-pwa-ios-nube-zero-knowledge.md) (PWA/iOS). Este ADR no custodia claves de contenido ni blobs clínicos.

La inferencia en infraestructura de MedNexo (modelo local del servidor, RAG pesado, embeddings) está permitida sin TEE porque no hay un tercero procesando el dato. Requisitos:

- Texto seudonimizado.
- Sin retención de prompts/respuestas.
- Sin logs de texto.
- Acceso restringido y auditado.
- Cifrado en tránsito y en reposo.
- Borrado de artefactos temporales al terminar la petición.

Si el servidor propio no tiene modelo capaz, la consulta no se envía a un tercero sin TEE; se queda en local/DLC.

### 2.8 Cuotas y entitlements

| Plan | IA de servidor | Límite inicial (configurable) | Fallback |
|---|---|---|---|
| Light | No | 0 | Heurístico/DLC local. |
| Base | Sí, limitada | Cuota diaria configurable (p. ej. 20 solicitudes/día) | 429 + local. |
| Plus | Sí, fair use | Límite alto + presupuesto de coste | 429 + local si se abusa. |
| Offline Plus | No (DLC local) | N/A | DLC local. |

Reglas:

- Contadores por usuario, endpoint y día.
- Reset a medianoche UTC configurable.
- `429` con `retry_after` y motivo.
- Override administrativo auditado.
- Presupuesto global de coste y alertas.
- Kill switch global y por proveedor.
- Las cuotas no bloquean el trabajo local.

### 2.9 Retención y auditoría

| Dato | Retención | Notas |
|---|---|---|
| Prompt/respuesta | 0 | No se almacena. |
| Métricas de uso | 90 días | Sin texto; agregables. |
| Auditoría de llamadas IA | 180 días | `user_id`, tarea, modelo, tokens, coste, estado; sin texto. |
| Mapping local | 1 hora / fin de petición | Solo en dispositivo. |
| Logs de aplicación | 30 días | Sin cuerpos HTTP ni texto clínico. |

### 2.10 Matriz de fallback

| Situación | Comportamiento |
|---|---|
| Sin red | Heurístico/DLC local. |
| Sin TEE en proveedor externo | Servidor propio; si no hay, DLC local. |
| Cuota agotada | `429` + fallback local. |
| Filtro PII falla | Bloqueo; no se envía. |
| PII detectada en servidor | `400`; no se envía al modelo. |
| Proveedor externo falla | Reintento acotado; luego servidor propio/DLC. |
| Modelo local no disponible | DLC local o error accionable. |
| Kill switch activo | Todo a local. |

### 2.11 Controles de seguridad

- TLS 1.2+; pinning en Ola 4 (#151).
- JWT de acceso y refresh revocable.
- Rate limiting compartido (#123/#160).
- Secretos fuertes y rotación (#122/#132).
- Sin logs de prompts/respuestas.
- Límite de tamaño de petición y timeout.
- Circuit breaker por proveedor.
- Validación de salida: sin PII, sin instrucciones peligrosas, sin código.
- Prompt injection: instrucciones de sistema, sin herramientas, sin navegación, sin ejecución.
- Aislamiento de tenants y usuario.
- Auditoría de acceso a configuración y claves.

### 2.12 Privacidad y legal

#### Consentimiento

- Opt-in explícito, separado de métricas y errores.
- Explicación clara: qué se envía, a dónde, para qué, cuánto se retiene y cómo se revoca.
- Revocación inmediata; la app vuelve a local.

#### Política de privacidad

Debe dejar de afirmar “cero PII clínica en servidor” sin matices. Nueva redacción:

- El servidor recibe **texto clínico seudonimizado** para IA de servidor.
- No recibe nombres, cédulas, teléfonos, direcciones ni emails de pacientes.
- El mapping reversible permanece en el dispositivo.
- Los proveedores externos solo reciben texto seudonimizado y deben ofrecer TEE/ZDR.
- Retención: sin prompts/respuestas; métricas agregadas.
- Derechos: acceso, borrado, retirada de consentimiento.

#### DPIA / registro de tratamiento

Debe cubrir:

- Finalidad y base legal.
- Categorías de datos y titulares.
- Flujo y subencargados (OpenRouter, proveedores TEE).
- Transferencias internacionales.
- Retención y borrado.
- Riesgos y mitigaciones.
- Derechos y procedimiento de atención.

#### Data Safety

Declarar:

- Texto clínico seudonimizado enviado a servidor (Plus/cuota).
- Proveedores externos TEE/ZDR.
- Compras integradas y descarga de DLC.
- Cifrado en tránsito y en reposo.
- Borrado de cuenta y datos.

### 2.13 Go/no-go

La IA de servidor **no se activa en producción** hasta que:

- [x] ADR 0019 aprobado.
- [x] Filtro PII (#210) con 0 fugas en el corpus (#214).
- [ ] TEE/ZDR verificado con al menos un proveedor/modelo (#226).
- [ ] Gateway y cuotas implementados (#229/#231).
- [ ] Kill switch y presupuesto de coste (#232).
- [ ] Revisión de privacidad interna completada.
- [ ] Revisión legal externa completada antes de producción.
- [ ] #136 y #142 cerradas.

Si cualquiera falla, la IA de servidor permanece desactivada y el producto sigue funcionando en local.

---

## 3. Matriz de proveedores/modelos (plantilla)

| Proveedor | Modelo | TEE | ZDR | `allow_fallbacks` | Estado | Evidencia |
|---|---|---|---|---|---|---|
| OpenRouter / proveedor TEE | _pendiente #226_ | Sí/No | Sí/No | `false` | _pendiente_ | _enlace_ |
| Servidor propio | _modelo local_ | N/A | Sí | N/A | _pendiente_ | _ADR/issue_ |

---

## 4. Threat model resumido (STRIDE)

| Amenaza | Vector | Mitigación |
|---|---|---|
| **S**poofing | Suplantación de usuario/proveedor | JWT, TLS, allowlist, verificación de proveedor. |
| **T**ampering | Alteración de texto o respuesta | TLS, firma de paquetes, validación de salida. |
| **R**epudiation | Negar una llamada | Auditoría de metadatos sin texto. |
| **I**nformation disclosure | Fuga de PII | Seudonimización, mapping local, no logs, TEE/ZDR. |
| **D**enial of service | Abuso de cuota | Rate limit, cuotas, timeouts, circuit breaker. |
| **E**levation of privilege | Prompt injection / tools | Sin herramientas, instrucciones de sistema, validación. |

Riesgos específicos:

- **Prompt injection:** el texto del usuario puede intentar cambiar instrucciones; se ignoran instrucciones del usuario y se valida la salida.
- **Model inversion:** el texto seudonimizado reduce el riesgo, pero no es anonimización irreversible; el ADR lo declara.
- **Correlación:** tokens estables dentro de una petición; se cambian entre peticiones.
- **Proveedor no-TEE:** se bloquea; no hay fallback silencioso.
- **Logs accidentales:** se prohíbe registrar cuerpos; tests de fuga.

---

## 5. Alternativas consideradas

1. **Mantener IA de servidor desactivada:** rechazado para Plus; se mantiene como fallback si no hay TEE/legal.
2. **Mapping en servidor:** rechazado; aumenta el riesgo y contradice el principio de mapping local.
3. **Proveedores externos sin TEE:** rechazado; solo servidor propio o DLC.
4. **TEE para el servidor propio:** innecesario; el servidor propio no es un tercero.
5. **Cuotas fijas en código:** rechazado; configurables y auditables.
6. **Anonimización irreversible:** rechazado; se necesita reidentificación local para la nota.

---

## 6. Consecuencias

**Positivas:**

- El producto puede ofrecer IA de servidor sin enviar PII identificable.
- El mapping local reduce el impacto de una brecha en el servidor.
- TEE/ZDR limita la exposición en proveedores externos.
- El fallback local mantiene la app útil sin red.

**Negativas / trade-offs:**

- La seudonimización puede degradar la calidad del LLM en tareas que dependen de nombres/fechas.
- El coste de TEE/ZDR puede ser mayor.
- La latencia aumenta por la doble verificación PII.
- La revisión legal es un gate y puede retrasar la activación.
- La app debe gestionar mapping y reidentificación de forma robusta.

---

## 7. Preguntas abiertas

1. ¿Qué proveedor/modelo TEE cumple mejor coste/latencia? (#226)
2. ¿Cuál es la cuota inicial exacta de Base y el fair use de Plus? (#231)
3. ¿Se ofrecerá un modelo local de servidor o solo RAG + proveedor externo?
4. ¿Cómo se gestionan conversaciones multi-turno con tokens que cambian entre peticiones?
5. ¿Qué base legal se usará: consentimiento explícito o interés legítimo? (revisión legal)
6. ¿Se permitirá desactivar TEE por usuario? No; si no hay TEE, no hay externo.

---

## 8. Revisión de privacidad interna (cierre de #199)

- [ ] Flujo de datos revisado y aprobado.
- [ ] Tabla “se envía / no se envía” revisada.
- [ ] Contrato de tokens y mapping local revisado.
- [ ] Política de TEE/ZDR revisada.
- [ ] Matriz de cuotas y fallback revisada.
- [ ] Riesgos de prompt injection y fuga revisados.
- [ ] Cambios de `privacy.html`, DPIA y Data Safety identificados.
- [ ] Revisión legal externa marcada como pendiente antes de producción.

---

## 9. Referencias

- [ADR 0003](0003-anonimizacion-tres-puertas.md) — anonimización en tres puertas.
- [ADR 0005](0005-local-first-cifrado.md) — local-first; §2.1 matizada.
- [ADR 0007](0007-telemetria-pii-free.md) — telemetría PII-free.
- [ADR 0008](0008-recorte-backend-mvp.md) — activación de IA de servidor.
- [ADR 0014](0014-tls-trust-store.md) — TLS y pinning.
- [ADR 0017](0017-modelo-v2-paciente-fragmento-ancla.md) — modelo local v2.
- [ADR 0018](0018-pwa-ios-nube-zero-knowledge.md) — PWA/iOS, nube Zero-Knowledge y sincronización (TEE ≠ ZK).
- [ADR 0020](0020-rag-clinico-licencias-dlc.md) — RAG y DLC.
- Issues: #210, #214, #226, #227, #229, #231, #232, #136, #142.
