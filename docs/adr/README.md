# Architecture Decision Records (ADRs) — MedNexo

Índice de decisiones arquitectónicas vigentes del proyecto:

| ADR | Título | Estado |
|---|---|---|
| [0001](0001-monorepo.md) | Estructura de monorepo | Aceptado |
| [0002](0002-ai-stateless.md) | Servicio de IA stateless | Aceptado (en pausa en MVP) |
| [0003](0003-anonimizacion-tres-puertas.md) | Anonimización en tres puertas (DeID) | Aceptado |
| [0004](0004-presupuesto-ram.md) | Presupuesto de RAM y modelos por defecto | Aceptado (en pausa en MVP) |
| [0005](0005-local-first-cifrado.md) | Pivote local-first estricto, cifrado local y recuperación de clave | Aceptado / §2.1 y §2.4 matizadas por 0018 y 0019 |
| [0006](0006-modelo-plantilla-nota-campo.md) | Modelo lógico local (`Plantilla / Nota / Campo`) y versionado | Aceptado / §2.1 supersedida por 0017 |
| [0007](0007-telemetria-pii-free.md) | Lista blanca de egresos y reglas de telemetría PII-free | Aceptado |
| [0008](0008-recorte-backend-mvp.md) | Recorte del backend MVP y protocolo de reactivación de IA de servidor | Aceptado / §2.3 actualizada por 0018 y 0019 |
| [0009](0009-eleccion-bd-local-cifrada.md) | Elección de BD local cifrada (`Drift + SQLite3MultipleCiphers`) | Aceptado |
| [0010](0010-ocr-on-device-y-mapeo-heuristico.md) | OCR on-device (`ML Kit`) y mapeo heurístico a campos | Aceptado |
| [0011](0011-motor-calculadoras-declarativo.md) | Motor declarativo de calculadoras basado en JSON `v1` | Aceptado |
| [0012](0012-oauth-google-allowlist-demo-cerrada.md) | OAuth con Google, allowlist y demo cerrada | Aceptado |
| [0013](0013-rate-limiting-postgres-y-redis.md) | Rate limiting compartido: Postgres ahora, Redis como evolución | Aceptado / recomendación abierta |
| [0014](0014-tls-trust-store.md) | Confianza TLS: trust store del sistema, pinning diferido a Ola 4 (#151) | Aceptado / pinning pendiente |
| [0015](0015-validacion-uploads-y-sandbox-ia.md) | Validación de uploads y sandbox de OCR/ASR | Aceptado |
| [0016](0016-supply-chain-ci.md) | Cadena de suministro: pins por SHA/digest, locks, escaneos y procedencia | Aceptado |
| [0017](0017-modelo-v2-paciente-fragmento-ancla.md) | Modelo local v2: paciente, encuentro, fragmento, ancla y embedding | Aceptado / §2.2, §2.4 y §2.13 matizadas por 0018 |
| [0018](0018-pwa-ios-nube-zero-knowledge.md) | PWA/iOS, nube Zero-Knowledge y sincronización del modelo v2 | Aceptado |
| [0019](0019-ia-servidor-seudonimizada-tee-cuotas.md) | IA de servidor seudonimizada, TEE y cuotas | Aceptado / matizado por 0018 y 0021; revisión legal pendiente |
| [0020](0020-rag-clinico-licencias-dlc.md) | RAG clínico, licencias y paquete DLC | Aceptado / revisión legal pendiente |
| [0021](0021-mlkit-entity-extraction-pii.md) | ML Kit Entity Extraction no se usa como tercera capa PII | Aceptado (no-go) |
| [0022](0022-consolidacion-rag-y-artefactos-hf.md) | Consolidación de la documentación RAG y descarga de artefactos desde HF | Aceptado |

> **Nota de numeración:** el ADR 0018 se numeró entre 0017 y 0019 porque quedó reservado por la replanificación PWA/Zero-Knowledge (#247). Ya está aceptado y enlazado en la tabla.
