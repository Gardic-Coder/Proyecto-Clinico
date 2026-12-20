# AGENTS.md — MedNexo (`Proyecto-Clinico`)

Guía operativa para agentes de código que trabajan en este monorepo. El detalle
completo está en [`CONTRIBUTING.md`](CONTRIBUTING.md) y en [`docs/`](docs/).

## Reglas duras

1. **Sin PHI:** nunca introduzcas datos reales de pacientes en código, tests,
   fixtures, issues, logs ni telemetría.
2. **Sin binarios en git:** modelos (`.onnx`, `.safetensors`, `.pt`), bases
   (`.db`, `.sqlite`), vectores (`.npy`, `.parquet`), paquetes (`.tar.gz`) y PDFs
   de corpus se descargan fuera del repo. `make rag-check` lo verifica.
3. **Sin secretos:** no commitees `.env`, tokens, claves privadas ni credenciales.
   La clave pública de firma del RAG sí se versiona.
4. **No reescribas trabajo ajeno:** hay ramas y cambios locales en curso; no hagas
   `reset`, `checkout` ni borrados destructivos sin confirmación.
5. **Local-first:** el servidor no almacena PII; la app no descarga de Hugging Face
   ni maneja `HF_TOKEN`.

## Mapa rápido

| Ruta | Qué hay |
| :--- | :--- |
| `apps/api` | API Go (auth, jobs, DeID, capabilities). |
| `apps/mobile` | App Flutter (Android/iOS/PWA, local-first). |
| `services/ai` | FastAPI stateless (OCR, ASR, DeID) y descarga de modelos. |
| `packages/contracts` | JSON Schemas y fixtures compartidos. |
| `infra/` | Compose, Dockerfiles, despliegue y lock del RAG. |
| `bench/` | Benchmarks y corpus sintéticos (DeID/OCR/ASR). |
| `docs/` | Documentación y ADRs. |
| `docs/rag/` | **Contrato de integración del RAG clínico.** |

## RAG clínico

**Puerta de entrada:** [`docs/rag/README.md`](docs/rag/README.md).

- Artefactos `v0.1.0` en el dataset privado `Gardic/mednexo-rag`; revisión fijada
  en [`infra/rag/rag.lock.json`](infra/rag/rag.lock.json).
- Descarga y verificación:
  ```bash
  export HF_TOKEN=...      # solo lectura; no lo pongas en la app
  make rag-fetch           # perfiles: release | server | mobile
  make rag-verify
  ```
- Modelos de embeddings:
  ```bash
  make models-embeddings   # e5-small ONNX INT8 (móvil) + bge-m3 (servidor)
  ```
- Contrato de las 8 capacidades offline (prefijos `passage:`/`query:`, umbrales,
  flujo Flutter): [`docs/rag/guia-integracion-offline.md`](docs/rag/guia-integracion-offline.md).
- Licencias: [`docs/rag/licencias-y-fuentes.md`](docs/rag/licencias-y-fuentes.md).
  **`v0.1.0` es solo evaluación interna; no es publicable como comercial.**
- Arquitectura: [ADR 0020](docs/adr/0020-rag-clinico-licencias-dlc.md) y
  [ADR 0022](docs/adr/0022-consolidacion-rag-y-artefactos-hf.md).

## Convenciones

- Documentación en español, archivos en `kebab-case` y enlaces relativos.
- Decisiones de arquitectura: nuevo ADR en `docs/adr/` y fila en el índice.
- Commits: `tipo(lane): resumen` (ver `CONTRIBUTING.md`).
- Antes de abrir PR: `make check` (o los checks que apliquen) y `make rag-check`.

## Al tocar RAG

1. Lee `docs/rag/README.md` y el ADR 0022 antes de cambiar rutas, versiones o
   umbrales.
2. No edites `configs/rag/` como si fuera el pipeline: cambia el original en
   `mednexo-ml` y vuelve a copiar.
3. Si actualizas un artefacto, cambia `infra/rag/rag.lock.json`, el manifiesto y la
   documentación en el mismo PR.
4. No expongas `HF_TOKEN` en Flutter, en la PWA ni en logs.
5. Si el cambio afecta a licencias, actualiza `docs/rag/licencias-y-fuentes.md` y
   ejecuta el gate `production` del pipeline.
