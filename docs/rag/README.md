# RAG clínico — documentación de integración

> **Estado:** artefactos `v0.1.0` construidos y publicados en Hugging Face privado.
> La integración en producto (API Go, app Flutter y servicio Python) está en curso.
> **Contratos:** [ADR 0020](../adr/0020-rag-clinico-licencias-dlc.md) (RAG, licencias y
> DLC) y [ADR 0022](../adr/0022-consolidacion-rag-y-artefactos-hf.md) (consolidación
> de documentación y descarga desde HF).

Este directorio es la puerta de entrada para cualquier persona o agente que vaya a
integrar el RAG clínico en `Proyecto-Clinico`. El **código que construye** los
artefactos sigue viviendo en el repo hermano
[`Gardic-Coder/mednexo-ml`](https://github.com/Gardic-Coder/mednexo-ml); aquí solo
se documenta el contrato y se descargan los artefactos ya publicados.

---

## 1. Qué RAG existe

| RAG | Modelo de embeddings | Almacén | Corpus | Uso |
| :--- | :--- | :--- | ---: | :--- |
| **Servidor (pesado)** | `BAAI/bge-m3` (1024 dim, L2) | PostgreSQL + `pgvector` | 21 373 chunks | Plan Plus, PWA y app nativa con red |
| **Ligero (offline / DLC)** | `intfloat/multilingual-e5-small` (384 dim, L2, INT8) | SQLite `rag_ligero.db` + FTS5 | 5 849 chunks + 14 503 códigos CIE-10 | App nativa Android/iOS sin red |

Ambos RAG comparten los mismos `chunk_id` y metadatos (paridad verificada). El RAG
ligero se distribuye como paquete DLC firmado; **la PWA nunca descarga el DLC** y
usa siempre el RAG de servidor.

### Artefacto `v0.1.0`

| Dato | Valor |
| :--- | :--- |
| Dataset HF (privado) | `Gardic/mednexo-rag` |
| Revisión fijada | `b7e4a28cac4c7b7e498720b77882ba5918e3d397` |
| Versión | `0.1.0` |
| `min_app` | `0.2.0` |
| Plataformas DLC | `android`, `ios` |
| `pwa_uses_server` | `true` |
| Chunks servidor / móvil | 21 373 / 5 849 |
| Códigos CIE-10 | 14 503 |
| `rag_ligero.db` | 75 423 744 B (72 MB) |
| Tarball DLC | 38 118 054 B (36.4 MB) |
| Dump `pgvector` | 129 753 215 B (123.7 MB) |
| Firma | Ed25519 sobre `manifest.json` |

---

## 2. Descarga y verificación

Los binarios **no se versionan en git**. Se descargan del dataset privado de HF con
una revisión fijada y se verifican contra `infra/rag/rag.lock.json`:

```bash
export HF_TOKEN=...            # o define HF_TOKEN en .env
make rag-fetch                 # perfil "release": db, tarball, manifiesto y hashes
make rag-verify                # comprueba hashes y firma Ed25519
```

El token solo necesita permiso de lectura sobre `Gardic/mednexo-rag`.

Perfiles disponibles:

| Perfil | Qué descarga |
| :--- | :--- |
| `release` (por defecto) | `rag_ligero.db`, tarball, `manifest.json`, `SHA256SUMS`, `release_index.json` |
| `server` | `release` + dump `pgvector` + esquema SQL + `embed_report.json` |
| `mobile` | `release` + matrices `.npy` + `chunk_ids.json` + `cie10_codes.json` |

```bash
make rag-fetch RAG_PROFILE=server
make rag-fetch RAG_PROFILE=mobile
```

Destino: `infra/models/rag/v0.1.0/...` (ignorado por git). El detalle de rutas,
tamaños y SHA-256 está en [`artefactos-y-descarga.md`](artefactos-y-descarga.md).

| Comando | Qué hace |
| :--- | :--- |
| `make rag-fetch` | Descarga el perfil `release` (o `RAG_PROFILE=server\|mobile`). |
| `make rag-verify` | Verifica SHA-256 y firma Ed25519 de lo descargado. |
| `make models-embeddings` | Descarga e5-small (móvil) y bge-m3 (servidor) con revisión fijada. |
| `make rag-check` | Verificación offline: lock, clave, enlaces y ausencia de binarios. |

---

## 3. Documentos

| Documento | Contenido |
| :--- | :--- |
| [`guia-integracion-offline.md`](guia-integracion-offline.md) | Contrato de las 8 capacidades e5-small: prefijos, umbrales, esquemas, flujo Flutter y reglas de privacidad. |
| [`artefactos-y-descarga.md`](artefactos-y-descarga.md) | Inventario de artefactos, coordenadas HF, hashes, fetch/verify y carga en servidor. |
| [`licencias-y-fuentes.md`](licencias-y-fuentes.md) | Atribuciones, licencias por fuente y gate `production`. **Leer antes de publicar.** |
| [`pipeline-colab.md`](pipeline-colab.md) | Cómo se generaron los vectores y el paquete DLC en Colab T4. |
| [`../../configs/rag/README.md`](../../configs/rag/README.md) | Anclas, golden sets y fixtures de integración copiados del pipeline. |

Documentación de producto relacionada:

- [ADR 0017 — modelo paciente/fragmento/ancla](../adr/0017-modelo-v2-paciente-fragmento-ancla.md)
- [ADR 0019 — IA de servidor seudonimizada](../adr/0019-ia-servidor-seudonimizada-tee-cuotas.md)
- [ADR 0020 — RAG clínico, licencias y DLC](../adr/0020-rag-clinico-licencias-dlc.md)
- [ADR 0022 — consolidación de docs y artefactos HF](../adr/0022-consolidacion-rag-y-artefactos-hf.md)

---

## 4. Orden de integración recomendado

1. **Servidor:** cargar el dump en PostgreSQL + `pgvector` y exponer búsqueda con
   citas (`source_file`, `page_start`, `page_end`, `section`). Abstenerse cuando no
   haya evidencia suficiente; el umbral `0.86` del contrato es de `e5-small` y debe
   recalibrarse para `bge-m3`.
2. **DLC móvil:** servir el tarball firmado desde la API (nunca desde HF en la app),
   verificar Ed25519 + `min_app` + `SHA-256`, instalar de forma atómica en
   `models/rag/<version>/` y mantener rollback.
3. **Capacidades offline:** cargar el ONNX INT8 de `multilingual-e5-small` en un
   `Isolate` dedicado y habilitar, en este orden: mapeo de campos + vitales,
   sugerencias CIE-10, alertas de alergias, cruce de historial, búsqueda global,
   recomendación de plantilla y libreta inteligente.
4. **Evaluación:** usar los golden sets de `configs/rag/` y los umbrales del
   contrato antes de publicar una nueva versión.

La secuencia detallada y los umbrales exactos están en
[`guia-integracion-offline.md`](guia-integracion-offline.md).

---

## 5. Reglas duras

1. **Sin PHI:** el corpus es literatura pública o autorizada; nunca datos de pacientes.
2. **Sin binarios en git:** `.db`, `.npy`, `.onnx`, `.tar.gz`, parquet, PDFs de
   corpus y vectores se descargan de HF. El guardarraíl es `make rag-check`.
3. **Sin tokens HF en la app:** el servidor es la única puerta de descarga.
4. **Sin descargas sin pin:** siempre revisión de dataset y SHA-256 del lock.
5. **Sin publicar `v0.1.0` como comercial:** contiene fuentes no comerciales y
   propietarias (ver [`licencias-y-fuentes.md`](licencias-y-fuentes.md)).

---

## 6. Sincronía con `mednexo-ml`

La documentación de integración se mantiene **copiada** en ambos repos para que los
agentes del producto no dependan del repo de ML. Si cambia un contrato:

1. actualiza el original en `mednexo-ml/docs/`;
2. actualiza la copia en `docs/rag/` (y la cabecera con el commit de origen);
3. ejecuta `make rag-check`.
