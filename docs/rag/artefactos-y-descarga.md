# Artefactos RAG y descarga desde Hugging Face

> **Regla:** los artefactos no se versionan en git. La fuente es el dataset privado
> `Gardic/mednexo-rag` y la puerta de descarga es `make rag-fetch`, que fija revisión
> y verifica SHA-256 + firma Ed25519 contra `infra/rag/rag.lock.json`.

---

## 1. Coordenadas

| Campo | Valor |
| :--- | :--- |
| Repo HF | `Gardic/mednexo-rag` (`repo_type=dataset`, privado) |
| Revisión fijada | `b7e4a28cac4c7b7e498720b77882ba5918e3d397` |
| Versión | `0.1.0` |
| Lock | [`infra/rag/rag.lock.json`](../../infra/rag/rag.lock.json) |
| Clave pública | [`infra/rag/keys/rag_signing_public.pem`](../../infra/rag/keys/rag_signing_public.pem) |
| Token | `HF_TOKEN` con permiso de **lectura** (nunca en la app) |

La revisión es un commit, no una rama: si el dataset cambia, la descarga sigue
siendo reproducible hasta que se actualice el lock de forma explícita.

---

## 2. Inventario `v0.1.0`

Rutas relativas a la raíz del dataset. `release` es el perfil por defecto.

| Perfil | Ruta | Bytes | SHA-256 |
| :--- | :--- | ---: | :--- |
| `release` | `v0.1.0/05_release/v0.1.0/manifest.json` | 1 124 | `108918f883a66f901ff6b8521e2d7185d600231ff153a589717b22cc7d35ba39` |
| `release` | `v0.1.0/05_release/v0.1.0/SHA256SUMS` | 251 | `ddff0c2fbe281f3de4956a60d1fea379834dcde2d93712160ee5e698874f9b2d` |
| `release` | `v0.1.0/05_release/release_index.json` | 41 | `4769316d24f281b10589364c16859de0721ad683ec143a2802e7cea6d3f4f169` |
| `release` | `v0.1.0/05_release/v0.1.0/rag_ligero.db` | 75 423 744 | `d197a3138b78e230a6ab5468844bd13aa002e3b9067019f02ece7a27f10ac218` |
| `release` | `v0.1.0/05_release/v0.1.0/rag_ligero_v0.1.0.tar.gz` | 38 118 054 | `0bf331a0441ca68a92af57af42d4698e0b282774849ddc365dfbaeb305df632e` |
| `server` | `v0.1.0/04_vectors/server/rag_servidor_pgvector.jsonl.gz` | 129 753 215 | `2b477bf2a495779b74a09b68740eec1d61e489535d8021ed3b4591a4008e670a` |
| `server` | `v0.1.0/04_vectors/server/schema_pgvector.sql` | 1 108 | `984bb3df615012883b57e23ad693b71d63238ba187ff14122b71f4cae2bd08b1` |
| `server` | `v0.1.0/04_vectors/embed_report.json` | 1 084 | `8ce7475836a3f1babf02181f760a535ec61ba8f12342b18cd058dd06013a0e53` |
| `mobile` | `v0.1.0/04_vectors/mobile/embeddings_chunks.npy` | 8 984 192 | `85a0b08a4cc999578720b8815b1ea9ccfcc2b41193c46cb438d06b90b04a0852` |
| `mobile` | `v0.1.0/04_vectors/mobile/embeddings_cie10.npy` | 22 276 736 | `52bf420657d5d88d18b37644987d18ef38da056f7e528f7c7f5a3c27228ea8ae` |
| `mobile` | `v0.1.0/04_vectors/mobile/chunk_ids.json` | 116 981 | `5bb20c95f83ec3908de1418198ab914a122d8f36dd5db5ee5375f641fe9aae73` |
| `mobile` | `v0.1.0/04_vectors/mobile/cie10_codes.json` | 114 850 | `3a7f9a24759d317fb6ee2d5e63af5277671e6b2df09cf7d1eaddf027b4b31d46` |

Los perfiles son acumulativos:

- `release`: manifiesto, hashes, base SQLite y tarball firmado.
- `server`: `release` + dump `pgvector`, esquema y reporte de embeddings.
- `mobile`: `release` + matrices `.npy` y catálogos de IDs.

El corpus intermedio (`01_markdown`, `02_chunks`, `03_curated`) también está en el
dataset para auditoría, pero no se descarga con estos perfiles.

### Modelos de embeddings

No son parte del release RAG: se descargan de repos públicos de HF y se verifican
contra [`services/ai/models.lock.json`](../../services/ai/models.lock.json).

| Uso | Repo | Revisión | Archivos principales | Bytes |
| :--- | :--- | :--- | :--- | ---: |
| Móvil (DLC) | `intfloat/multilingual-e5-small` | `614241f622f53c4eeff9890bdc4f31cfecc418b3` | `onnx/model_qint8_avx512_vnni.onnx` + tokenizer/sentencepiece | 118 346 824 |
| Servidor | `BAAI/bge-m3` | `5617a9f61b028005a4858fdac845db406aefb181` | `onnx/model.onnx` (724 923) + `onnx/model.onnx_data` + tokenizer | 2 266 820 608 |

```bash
make models-embeddings                   # mobile + server
make models-embeddings EMBEDDINGS=mobile # solo el modelo del DLC
```

Destino: `infra/models/embeddings/mobile/` y `infra/models/embeddings/server/`.
El móvil se empaqueta/exporta para Flutter; el servidor se queda en la VPS y no se
incluye en la app.

---

## 3. Descarga

```bash
export HF_TOKEN=hf_...        # o define HF_TOKEN en .env (solo lectura)
make rag-fetch                # perfil release
make rag-fetch RAG_PROFILE=server
make rag-fetch RAG_PROFILE=mobile
```

El primer `make rag-fetch` crea un entorno aislado en `scripts/rag/.venv/`
(`huggingface_hub` + `cryptography`). No modifica el entorno del proyecto.

Destino (ignorado por git):

```text
infra/models/rag/
└── v0.1.0/
    ├── 04_vectors/
    │   ├── embed_report.json
    │   ├── mobile/...
    │   └── server/...
    └── 05_release/
        ├── release_index.json
        └── v0.1.0/
            ├── manifest.json
            ├── SHA256SUMS
            ├── rag_ligero.db
            └── rag_ligero_v0.1.0.tar.gz
```

La ruta refleja el árbol del dataset porque las rutas del lock son las del repo HF.
Usa `--dest` si necesitas otro destino:

```bash
scripts/rag/.venv/bin/python scripts/rag/fetch.py --profile server --dest /tmp/rag
```

---

## 4. Verificación

```bash
make rag-verify
```

Comprueba, en este orden:

1. **SHA-256 por archivo** contra `infra/rag/rag.lock.json`.
2. **`SHA256SUMS`** del release (`manifest.json`, `rag_ligero.db`, tarball).
3. **Firma Ed25519** del manifiesto con
   `infra/rag/keys/rag_signing_public.pem`.
4. **Coherencia** entre manifiesto y lock: versión, `min_app`, plataformas y modelo.

La firma se calcula sobre el JSON canónico del manifiesto sin el campo
`signature_ed25519`, con claves ordenadas y separadores compactos:

```python
json.dumps(unsigned, sort_keys=True, separators=(",", ":"), ensure_ascii=False)
```

Si la firma o un hash no coinciden, el script falla y no deja el artefacto como
válido. No hay modo “continuar igual”.

---

## 5. Uso en servidor (`pgvector`)

1. Descarga el perfil `server`.
2. Aplica `04_vectors/server/schema_pgvector.sql` sobre PostgreSQL 18 con la
   extensión `vector` (la imagen `pgvector/pgvector:pg18` ya la incluye).
3. Carga `rag_servidor_pgvector.jsonl.gz` en `rag_chunks` y `rag_cie10`.
   Cada línea es un JSON con las columnas del esquema; conserva `text` y
   `metadata` para las citas.
4. Verifica conteos: 21 373 chunks y 14 503 códigos CIE-10.
5. La consulta de servidor debe usar `bge-m3` con `query:` para la consulta y
   `passage:` para los documentos, y devolver cita exacta. El umbral de abstención
   del RAG ligero (`0.86`) es específico de `e5-small`; **no lo reutilices para
   `bge-m3`** sin recalibrar.

El detalle de la consulta híbrida y los umbrales está en
[`guia-integracion-offline.md`](guia-integracion-offline.md).

---

## 6. Uso en móvil (DLC)

1. Sirve `rag_ligero_v0.1.0.tar.gz` desde la API de MedNexo (nunca desde HF en la app).
2. La app verifica, antes de instalar:
   - firma Ed25519 del `manifest.json` con la clave pública embebida;
   - `min_app` contra la versión instalada;
   - `platforms` (solo `android`/`ios`; nunca PWA);
   - `SHA-256` del tarball.
3. Instala de forma atómica en `models/rag/<version>/` y actualiza `current.json`.
4. Conserva la versión anterior hasta validar la nueva (rollback).
5. El modelo `multilingual-e5-small` ONNX INT8 se descarga aparte con
   `make models-embeddings`; no va dentro del APK base.

`rag_ligero.db` contiene `chunks`, `chunks_fts`, `cie10` y `cie10_fts`; las
matrices `.npy` permiten cargar los vectores en RAM (~9 MB + ~21 MB) y evitar
leer BLOBs en cada consulta.

---

## 7. Actualizar a una versión nueva

1. Ejecuta el pipeline en `mednexo-ml` y publica el release en HF.
2. Copia los nuevos `sha256` del `manifest.json`/`SHA256SUMS` a
   `infra/rag/rag.lock.json`.
3. Actualiza `revision` con el commit del dataset y `latest` con la versión.
4. Actualiza la tabla de este documento y el ADR 0022 si cambia el contrato.
5. `make rag-verify` y `make rag-check` deben pasar antes del PR.

---

## 8. Problemas comunes

| Síntoma | Causa / solución |
| :--- | :--- |
| `401` o `404` al descargar | El repo es privado: revisa `HF_TOKEN` y que tenga permiso de lectura. |
| `ModuleNotFoundError: huggingface_hub` | Ejecuta `make rag-fetch`; crea el venv aislado automáticamente. |
| `No module named cryptography` | Borra `scripts/rag/.venv/` y vuelve a ejecutar `make rag-fetch`. |
| `sha256 no coincide` | El dataset cambió o la descarga está corrupta. No fuerces: revisa el lock y vuelve a descargar. |
| `firma Ed25519 inválida` | El manifiesto no es el publicado o la clave pública no corresponde. Detente y audita. |
