# Flujo B — modelos propios

El código de entrenamiento, destilación y evaluación **no vive en este repositorio**.
Vive en el repositorio hermano:

**<https://github.com/Gardic-Coder/mednexo-ml>**

## Por qué está separado

El flujo A (app Flutter + API Go) y el flujo B (modelos propios) tienen ciclos,
dependencias y entornos distintos. Separarlos evita colisiones de ramas y permite
que cada uno tenga su propio CI: CPU rápido para el producto, GPU/Colab para el ML.

## Qué contiene el repo ML

- Corpus sintético con ground truth exacto.
- Shards con manifiesto JSONL y reanudación.
- Entrenamiento, evaluación y exportación ONNX.
- Notebooks finos para Colab free.
- Contrato del catálogo de modelos.

## Qué NO contiene

- Datos de pacientes.
- Pesos ni artefactos.
- La app ni la API.

Los artefactos viven en Hugging Face **privado** y se referencian por revisión
inmutable. El servidor es el único que los lee; la app los descarga del servidor.

## RAG clínico (integración en producto)

El pipeline RAG vive en `mednexo-ml`. La **documentación de integración** y los
fixtures se copian aquí para que los agentes del producto no dependan del repo de ML:

- [`docs/rag/README.md`](../docs/rag/README.md) — índice y estado.
- [`docs/rag/guia-integracion-offline.md`](../docs/rag/guia-integracion-offline.md) — contrato de las 8 capacidades offline.
- [`docs/rag/artefactos-y-descarga.md`](../docs/rag/artefactos-y-descarga.md) — artefactos `v0.1.0`, HF y verificación.
- [`docs/rag/licencias-y-fuentes.md`](../docs/rag/licencias-y-fuentes.md) — licencias y gate de producción.
- [`configs/rag/`](../configs/rag/) — anclas, golden sets y `sources.yaml`.

Los artefactos `v0.1.0` están en el dataset privado `Gardic/mednexo-rag` con
revisión fijada en [`infra/rag/rag.lock.json`](../infra/rag/rag.lock.json). No se
versionan binarios: `make rag-fetch` + `make rag-verify` los descargan y verifican.

> **Licencias:** `v0.1.0` es solo para evaluación interna (fuentes NC y propietarias).

## Contrato con el producto

- [`docs/catalog-contract.md`](https://github.com/Gardic-Coder/mednexo-ml/blob/develop/docs/catalog-contract.md)
- [`src/mednexo_ml/catalog/schema.json`](https://github.com/Gardic-Coder/mednexo-ml/blob/develop/src/mednexo_ml/catalog/schema.json)
- Consumidores: #56 (API) y #57 (app).

## Issues

El backlog del flujo B sigue en este repositorio (#59–#64) para que el avance sea
visible en el tablero del MVP. El repo ML solo referencia y comenta resultados.

- #59 scaffold del pipeline ML
- #60 extracción de campos
- #61 OCR
- #62 ASR
- #63 evaluación y model cards
- #64 ADR del catálogo
