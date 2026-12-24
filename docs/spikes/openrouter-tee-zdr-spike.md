# Spike #226 — Validación de proveedores TEE y Zero Data Retention (ZDR) en OpenRouter

- **Estado:** Completado — **Decisión: GO condicional (estricto TEE + ZDR + sin fallback)**
- **Alineación:** ADR 0018 (PWA/iOS/ZK), ADR 0019 (IA de servidor seudonimizada), SEC-21 (`#142`)
- **Política máquina:** [`packages/contracts/policies/openrouter-tee-allowlist.v1.json`](../../packages/contracts/policies/openrouter-tee-allowlist.v1.json)

## 1. Cobertura de plataformas (Nativo + PWA)

- Tanto **Android/iOS** como **PWA** consumen el mismo cliente OpenRouter en `apps/api` (`#227`), siempre después del Gateway PII fail-closed (`#229`).
- **OCR y ASR** no envían audio/imagen a LLMs externos; se ejecutan en workers internos (`#255`) o localmente en móvil. Solo el texto ya **seudonimizado** entra a mapeo complejo (`#230`) o consulta clínica RAG (`#233`).
- Si ningún proveedor TEE autorizado está disponible o falla la verificación de respuesta, el sistema **falla cerrado** (`NO-GO` runtime): la PWA degrada a modo solo nube ZK + heurístico local sin enviar datos a proveedores estándar.

## 2. Requisitos contractuales y técnicos en OpenRouter

Cada llamada enviada a `https://openrouter.ai/api/v1/chat/completions` DEBE incluir el bloque `provider`:

```json
{
  "provider": {
    "only": ["phala", "tinfoil"],
    "allow_fallbacks": false,
    "data_collection": "deny",
    "zdr": true,
    "require_parameters": true
  }
}
```

Además, el cliente valida en la respuesta HTTP que el campo `provider` devuelto pertenezca estrictamente a `allowed_providers` (defensa en profundidad contra enrutamiento inesperado).

## 3. Matriz inicial de proveedores TEE + ZDR

| Proveedor | Atestación Hardware | ZDR | Entrenamiento | Plataformas | Estado |
|---|---|---|---|---|---|
| `phala` | Intel TDX + NVIDIA H100 Confidential Computing | Sí (0 retención) | Opt-out contractual (`deny`) | Android, iOS, PWA | **Permitido (primario)** |
| `tinfoil` | AMD SEV-SNP + NVIDIA Confidential GPU | Sí (0 retención) | Opt-out contractual (`deny`) | Android, iOS, PWA | **Permitido (secundario TEE)** |
| Proveedores estándar sin enclave | Ninguna | Variable | Riesgo de retención / logging | — | **PROHIBIDO (`allow_fallbacks: false`)** |

## 4. Estimación de latencia y coste (flujos clínicos cortos)

| Flujo | Tokens típicos (in / out) | Modelo recomendado | Coste estimado / llamada (USD) | Objetivo p95 |
|---|---|---|---|---|
| Mapeo complejo plantilla → spans (`#230`) | ~1 200 / ~350 | `qwen/qwen-2.5-72b-instruct` | ~\$0.00067 | <= 2 500 ms |
| Consulta clínica RAG con citas (`#233`) | ~2 800 / ~600 | `meta-llama/llama-3.3-70b-instruct` | ~\$0.00160 | <= 3 500 ms |
| Pre-procesado media (OCR/ASR) | N/A (sin LLM externo) | Worker interno / local | \$0.00 LLM | <= 4 000 ms |

## 5. Decisión Go / No-Go

- **GO** para avanzar a `#227` (cliente Go OpenRouter TEE/ZDR), `#230` (mapeo a spans) y `#233` (consulta RAG) bajo las siguientes condiciones no negociables:
  1. Allowlist estricta de proveedores y modelos validada antes de emitir la solicitud HTTP.
  2. `allow_fallbacks: false`, `data_collection: "deny"`, `zdr: true` inmutables en código.
  3. Cero prompts y cero respuestas en logs, métricas o trazas.
  4. **NO-GO automático** en producción si `TEE_ALLOWED_PROVIDERS` queda vacío o `TEE_ZDR_REQUIRED=false` (`config.Load` impide el arranque, `#142`).
