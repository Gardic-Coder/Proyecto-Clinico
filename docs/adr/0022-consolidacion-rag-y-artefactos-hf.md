# ADR 0022 — Consolidación de la documentación RAG y descarga de artefactos desde HF

- **Estado:** Aceptado
- **Fecha:** 2026-12-06
- **Issue:** [#200](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/200)
- **Relacionado:** [ADR 0001](0001-monorepo.md), [ADR 0017](0017-modelo-v2-paciente-fragmento-ancla.md), [ADR 0019](0019-ia-servidor-seudonimizada-tee-cuotas.md), [ADR 0020](0020-rag-clinico-licencias-dlc.md)
- **Origen:** `mednexo-ml/docs/adr/0001-repositorio-separado.md`

---

## 1. Contexto

El pipeline RAG vive en el repo hermano `Gardic-Coder/mednexo-ml` porque necesita
GPU, notebooks, PDFs pesados y un CI distinto al del producto. El ADR 0001 de ese
repo decidió mantener también la documentación allí y publicar los artefactos en
Hugging Face privado.

Esa separación funciona para construir el RAG, pero deja a los agentes del producto
sin el contrato de integración en el árbol que editan. Además, los artefactos
publicados (`rag_ligero.db`, dump `pgvector`, matrices `.npy`, modelos ONNX) no
pueden versionarse en git: superan el límite de archivo de GitHub y ensuciarían el
historial del monorepo.

El release `v0.1.0` ya está construido y publicado en el dataset privado
`Gardic/mednexo-rag` con manifiesto firmado Ed25519 y `SHA256SUMS`.

---

## 2. Decisión

### 2.1 Documentación

1. La **documentación de integración** del RAG se copia a `Proyecto-Clinico/docs/rag/`
   para que esté disponible en el árbol de trabajo del producto.
2. Los originales se conservan en `mednexo-ml/docs/` (el pipeline sigue siendo su
   dueño). Cada copia lleva una cabecera con el commit de origen y la regla de
   sincronización.
3. Los fixtures pequeños (anclas, golden sets, casos CIE-10, `sources.yaml` y
   `rag.yaml`) se copian a `configs/rag/` por la misma razón.
4. `AGENTS.md` en la raíz enlaza `docs/rag/README.md` como puerta de entrada.

### 2.2 Artefactos y modelos

1. **No se versionan binarios** en `Proyecto-Clinico`: ni `.db`, ni `.npy`, ni
   `.onnx`, ni `.tar.gz`, ni parquet, ni PDFs de corpus.
2. La fuente sigue siendo el dataset privado `Gardic/mednexo-rag`. La revisión se
   fija en `infra/rag/rag.lock.json` (commit, no rama).
3. `make rag-fetch` descarga el perfil pedido (`release`, `server` o `mobile`) y
   verifica SHA-256 + firma Ed25519 contra `infra/rag/keys/rag_signing_public.pem`.
4. Los modelos de embeddings se descargan con `make models-embeddings`, usando
   `services/ai/models.lock.json` (revisión y SHA-256 fijados):
   - `intfloat/multilingual-e5-small` ONNX INT8 para el DLC móvil;
   - `BAAI/bge-m3` ONNX para el servidor.
5. La app **nunca** habla con Hugging Face ni maneja `HF_TOKEN`. El servidor de
   MedNexo es la única puerta de descarga del DLC.

### 2.3 Código del pipeline

`src/mednexo_ml`, `scripts/rag/`, `tests/`, `notebooks/` y los PDFs siguen en
`mednexo-ml`. Este ADR no migra el pipeline; solo consolida la documentación y el
consumo de artefactos en el producto.

### 2.4 Licencias

El release `v0.1.0` es **solo para evaluación interna**: contiene fuentes
`CC-BY-NC-SA` y tres libros propietarios. Cualquier release comercial debe pasar el
gate `production` del pipeline y una revisión legal externa. Ver
[`docs/rag/licencias-y-fuentes.md`](../rag/licencias-y-fuentes.md).

---

## 3. Consecuencias

### Positivas

- Un agente que trabaja en el producto encuentra el contrato RAG sin cambiar de repo.
- La descarga es reproducible y verificable: revisión fija, SHA-256 y firma.
- El monorepo no crece con cientos de MB de artefactos.
- Se mantiene la separación de ciclos de CI (producto rápido, ML con GPU).
- La app sigue sin secretos de HF y sin acceso directo al dataset.

### Negativas / trade-offs

- Hay documentación duplicada que puede divergir; se mitiga con cabeceras de origen
  y `make rag-check`.
- `make rag-fetch` requiere `HF_TOKEN` y red; en CI solo corre la verificación
  offline del lock.
- El equipo debe actualizar el lock cuando publique una versión nueva.
- La revisión legal del corpus sigue pendiente antes de producción.

---

## 4. Alternativas descartadas

| Alternativa | Motivo |
| :--- | :--- |
| Mover todo el pipeline a `Proyecto-Clinico` | Rompe el ADR 0001 de `mednexo-ml`, mete GPU/PDFs en el CI del producto y mezcla ciclos. |
| Versionar los artefactos con Git LFS | Añade coste y límites; el dataset HF ya es inmutable y firmado. |
| Descargar desde HF directamente en la app | Viola el ADR 0020: tokens en la app y pérdida del control de versiones/rollback. |
| Duplicar solo los docs sin lock ni verificación | La integración no sería reproducible ni auditable. |
| Publicar `v0.1.0` como comercial | Incumple las licencias `CC-BY-NC-SA` y propietarias. |

---

## 5. Referencias

- [`docs/rag/README.md`](../rag/README.md)
- [`docs/rag/artefactos-y-descarga.md`](../rag/artefactos-y-descarga.md)
- [`docs/rag/guia-integracion-offline.md`](../rag/guia-integracion-offline.md)
- [`docs/rag/licencias-y-fuentes.md`](../rag/licencias-y-fuentes.md)
- [`infra/rag/rag.lock.json`](../../infra/rag/rag.lock.json)
- [`scripts/rag/fetch.py`](../../scripts/rag/fetch.py)
- Issues: #195, #200, #220–#225.
