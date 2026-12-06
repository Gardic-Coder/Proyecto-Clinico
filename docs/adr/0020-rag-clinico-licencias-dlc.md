# ADR 0020 — RAG clínico, licencias y paquete DLC

- **Estado:** Aceptado (con revisión de privacidad/licencias interna; revisión legal externa pendiente antes de producción)
- **Fecha:** 2026-12-05
- **Issue:** [#200](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/200)
- **Relacionado:** [ADR 0005](0005-local-first-cifrado.md), [ADR 0007](0007-telemetria-pii-free.md), [ADR 0008](0008-recorte-backend-mvp.md), [ADR 0010](0010-ocr-on-device-y-mapeo-heuristico.md), [ADR 0017](0017-modelo-v2-paciente-fragmento-ancla.md), [ADR 0018](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/247) (PWA/ZK), [ADR 0019](0019-ia-servidor-seudonimizada-tee-cuotas.md).
- **Desbloquea:** #220, #221, #222, #223, #224, #225, #235, #236.

---

## 1. Contexto

El producto necesita dos RAG clínicos:

1. **RAG pesado (servidor):** búsqueda semántica sobre bibliografía médica extensa para el plan Plus y para asistir el mapeo complejo.
2. **RAG ligero (móvil / DLC):** el mismo corpus, vectorizado con el **mismo modelo ONNX INT8** que corre en Flutter, empaquetado en SQLite y descargado bajo demanda.

No existe todavía un pipeline de RAG en el repositorio. El `ml/` actual solo contiene documentación y el servicio `services/ai` está orientado a OCR/ASR/DeID. Por tanto, esta ADR define el pipeline completo, el contrato de datos y las reglas de licencia antes de implementar.

---

## 2. Decisión

### 2.1 Política de fuentes y licencias

**Principio:** solo se ingiere literatura pública o autorizada, nunca datos de pacientes. Si la licencia no es clara, **se excluye**.

#### Licencias permitidas

| Licencia | Uso comercial | Derivados | Obligaciones |
|---|---|---|---|
| Dominio público / CC0 | Sí | Sí | Atribución no obligatoria; conservar procedencia. |
| CC BY 4.0 | Sí | Sí | Atribución. |
| CC BY-SA 4.0 | Sí | Sí | Atribución + compartir igual; evaluar impacto en el RAG derivado. |
| Open Government Licence | Sí | Sí | Atribución. |
| Permiso escrito del titular | Sí | Según permiso | Conservar el permiso y la evidencia. |

#### Licencias excluidas

- Sin licencia / “all rights reserved”.
- CC BY-NC (no comercial).
- CC BY-ND (sin derivados).
- Contenido con datos de pacientes.
- Fuentes de procedencia dudosa o sin autor.
- Términos que prohíban indexación, embeddings o uso con IA.

#### Registro obligatorio por fuente

```json
{
  "source_id": "who-2024-hypertension",
  "title": "Guideline for the pharmacological treatment of hypertension in adults",
  "authors": ["World Health Organization"],
  "publisher": "WHO",
  "url": "https://...",
  "license": "CC-BY-4.0",
  "license_url": "https://creativecommons.org/licenses/by/4.0/",
  "retrieved_at": "2026-12-05",
  "sha256": "...",
  "specialty": "cardiología",
  "notes": "Documento público; verificar atribución."
}
```

El pipeline **falla** si falta `license`, `license_url` o `sha256`.

#### Atribución

- Cada chunk conserva `source_id`, `title`, `license` y `source_url`.
- Se genera un `ATTRIBUTIONS.md` con todas las fuentes y licencias.
- La app muestra la atribución en “Acerca de” o en la ficha del RAG.
- Si una licencia exige share-alike, se documenta cómo se comparte el RAG derivado.

#### Revisión

- Revisión interna de licencias antes de cerrar #200.
- Revisión legal externa antes de producción.
- Si una fuente esencial está restringida, se solicita permiso escrito; si no se obtiene, se excluye.

### 2.2 Pipeline de construcción

```mermaid
flowchart LR
    A[Recolección] --> B[Extracción de texto]
    B --> C[Limpieza]
    C --> D[Chunking semántico]
    D --> E[Metadatos]
    E --> F[Curación Batch]
    F --> G[Validación JSON]
    G --> H[Vectorización dual]
    H --> I[Empaquetado y firma]
    I --> J[Publicación]
```

#### Etapas

1. **Recolección:** descarga de PDFs desde fuentes oficiales; checksum y registro.
2. **Extracción:** texto nativo de PDF; fallback OCR por página si no hay texto.
3. **Limpieza:** encabezados, pies, números de página, columnas, guiones y artefactos.
4. **Chunking:** semántico, respetando secciones/tablas; 500–800 tokens con 10–15 % de solape.
5. **Metadatos:** fuente, página, sección, especialidad, patología, licencia, hash.
6. **Curación Batch:** modelos `(Batch)` de OpenRouter para corregir extracción, validar estructura y etiquetar.
7. **Validación:** JSON Schema; rechazo de chunks vacíos, duplicados o sin licencia.
8. **Vectorización dual:** servidor + ONNX ligero.
9. **Empaquetado:** SQLite comprimido, manifiesto y firma.
10. **Publicación:** servidor como única puerta de descarga.

### 2.3 Contrato de chunk

```json
{
  "chunk_id": "sha256:9f2c...",
  "source_id": "who-2024-hypertension",
  "page": 12,
  "section": "Diagnóstico",
  "text": "Se recomienda confirmar el diagnóstico con...",
  "token_count": 640,
  "specialty": "cardiología",
  "pathology": "hipertensión",
  "license": "CC-BY-4.0",
  "source_url": "https://...",
  "hash": "sha256:..."
}
```

Reglas:

- `chunk_id` determinista: `sha256(source_id | page | section | normalized_text)`.
- `chunk_id` es estable entre RAG pesado y ligero.
- `text` no contiene PII.
- `license` y `source_url` se conservan en el chunk.
- `token_count` se calcula con el tokenizer del modelo de embeddings.

### 2.4 Vectorización dual

| Aspecto | RAG pesado (servidor) | RAG ligero (DLC) |
|---|---|---|
| Modelo | Alta capacidad (a definir en #223) | ONNX INT8 multilingüe (a definir en #235/#223) |
| Dimensiones | 1024–3072 | 384–768 |
| Cuantización | float32/float16 | INT8 |
| Almacenamiento | pgvector | SQLite BLOB |
| Uso | Búsqueda servidor | Búsqueda offline |
| Chunk IDs | Los mismos | Los mismos |
| Metadatos | Los mismos | Los mismos |

Contrato de paridad:

1. Mismo `chunk_id`, texto y metadatos.
2. Mismo tokenizer/normalización declarados en el manifiesto.
3. El modelo ligero debe ser **exactamente** el que corre en Flutter.
4. Test de paridad: mismo chunk → mismo `chunk_id`; dimensiones/cuantización coinciden con el manifiesto.
5. Cualquier divergencia invalida el RAG ligero.

### 2.5 Manifiesto del paquete DLC

```json
{
  "package_version": "1.0.0",
  "rag_version": "2026-12-05",
  "corpus_version": "2026-12-05",
  "created_at": "2026-12-05T12:00:00Z",
  "embedding_model": "multilingual-e5-small",
  "embedding_revision": "int8-v1",
  "dims": 384,
  "quantization": "int8",
  "chunk_count": 50000,
  "size_bytes": 157286400,
  "sha256": "...",
  "signature": "ed25519:...",
  "min_app": "0.3.0",
  "license_summary": "CC-BY-4.0, CC0, OGL",
  "source_count": 12
}
```

Reglas:

- `package_version`, `rag_version` y `corpus_version` son independientes.
- `sha256` cubre el archivo comprimido.
- `signature` con Ed25519; la app incluye la clave pública.
- `min_app` evita instalar paquetes incompatibles.
- `license_summary` y `source_count` permiten auditoría rápida.

### 2.6 Empaquetado y distribución

- **Formato:** SQLite con tablas `chunks`, `embeddings` y `metadata`.
- **Compresión:** zstd/gzip; el tamaño debe cumplir #235.
- **Firma:** Ed25519; verificación antes de activar.
- **Descarga:** solo desde el servidor de MedNexo; HF privado como origen.
- **Tokens HF:** solo en servidor/entrenamiento; nunca en la app.
- **Instalación:** atómica en `models/rag/<version>/`; puntero `current.json`.
- **Rollback:** conservar la versión anterior hasta validar la nueva.
- **Cuota de disco:** configurable; limpieza LRU.

### 2.7 RAG pesado (servidor)

- PostgreSQL + pgvector.
- Tabla `rag_chunks` con `chunk_id`, `embedding`, metadatos y `source_id`.
- Búsqueda top-k con filtros por especialidad/patología.
- Devolución de citas: `source_id`, `page`, `section`, `source_url`.
- Sin datos de pacientes.
- Índice y consultas auditables.

### 2.8 Evaluación

- **Golden set:** preguntas clínicas con respuesta y citas.
- **Métricas:** recall@k, MRR, precisión de cita, groundedness, tasa de rechazo.
- **Slices:** especialidad, dificultad, idioma, tablas.
- **Revisión clínica:** un profesional valida respuestas y citas.
- **Regresión:** cada `rag_version` se evalúa antes de publicar.
- **Criterio de bloqueo:** si baja recall o aumenta alucinación, no se publica.

### 2.9 Versionado, actualización y rollback

- `corpus_version`: cambios en fuentes/chunks.
- `rag_version`: cambios en vectorización/índice.
- `package_version`: cambios en el paquete DLC.
- Versiones inmutables; no se sobrescribe un paquete publicado.
- Actualización: nuevo paquete → verificar → instalar atómico → validar → borrar anterior.
- Rollback: si falla la validación, volver al `current.json` anterior.
- Deprecación: anuncio, ventana de convivencia y retirada.

### 2.10 Gobernanza e incidentes

- Toda fuente nueva pasa por revisión de licencia.
- Si se detecta una fuente incorrecta o mal licenciada, se retira del corpus y se publica una nueva versión.
- Se documenta el incidente y se notifica si afecta a usuarios.
- No se usa el RAG para diagnóstico; solo para apoyo documental con citas.
- El RAG no sustituye el criterio médico.

### 2.11 Seguridad y supply chain

- Checksums de fuentes y paquetes.
- Firma de paquetes y verificación en la app.
- SBOM de ONNX Runtime y dependencias.
- Sin tokens HF en la app.
- Sin datos de pacientes en el corpus.
- Escaneo de dependencias y modelos.
- Revisión de licencias de modelos y tokenizers.

### 2.12 Presupuesto de tamaño y RAM

Vinculado a #235:

| Componente | Objetivo |
|---|---:|
| APK base | ≤ 80 MB |
| Modelo embeddings INT8 | ≤ 150 MB |
| RAG ligero comprimido | ≤ 150 MB |
| RAG ligero instalado | ≤ 300 MB |
| CIE-10 vectorizado | ≤ 20 MB |
| Paquete DLC total | ≤ 300 MB comprimido / ≤ 600 MB instalado |
| App + DLC instalados | ≤ 700 MB |
| RAM pico en 4 GB | ≤ 650 MB PSS |
| Cold start del isolate | ≤ 3 s |
| Consulta semántica p95 | ≤ 300 ms |
| Mapeo por nota | ≤ 800 ms |

Si el paquete no cabe, el fallback es:

1. Reducir dimensiones (384 → 256) o vocabulario.
2. Recortar el corpus a especialidades prioritarias.
3. Separar el DLC en packs por especialidad.
4. Usar un modelo más pequeño.

### 2.13 Relación con otros ADRs

- **ADR 0005:** el corpus es literatura pública, no datos clínicos de pacientes; el servidor no recibe PHI.
- **ADR 0007:** la telemetría del RAG no incluye texto ni consultas.
- **ADR 0008:** el RAG pesado es parte de la activación de IA de servidor.
- **ADR 0010:** el OCR on-device sigue siendo la vía para fotos de pacientes; el OCR del pipeline es para PDFs públicos.
- **ADR 0017:** los chunks y anclas comparten el modelo de metadatos y vectores.
- **ADR 0018:** la PWA no descarga DLC; su RAG es server-side y su almacenamiento es Zero-Knowledge. El DLC Offline Plus es solo para apps nativas.
- **ADR 0019:** las consultas al RAG de servidor se seudonimizan y no se registran.

---

## 3. Matriz de licencias (resumen operativo)

| Caso | Decisión |
|---|---|
| Dominio público / CC0 | Aceptar. |
| CC BY 4.0 | Aceptar con atribución. |
| CC BY-SA 4.0 | Aceptar solo si se cumple share-alike; revisar caso a caso. |
| OGL | Aceptar con atribución. |
| Permiso escrito | Aceptar si cubre uso comercial, embeddings y derivados. |
| CC BY-NC | Rechazar. |
| CC BY-ND | Rechazar. |
| Sin licencia | Rechazar. |
| Licencia dudosa | Rechazar hasta aclarar. |
| Contenido con pacientes | Rechazar siempre. |

---

## 4. Alternativas consideradas

1. **Un solo RAG (solo servidor):** rechazado; el DLC necesita offline.
2. **Un solo RAG (solo móvil):** rechazado; el servidor necesita mayor capacidad.
3. **Vectorizar el RAG ligero con otro modelo:** rechazado; debe ser exactamente el ONNX de Flutter.
4. **Descargar directamente de Hugging Face:** rechazado; el servidor es la única puerta y la app no maneja tokens HF.
5. **Incluir el RAG en el APK:** rechazado; infla el APK y contradice el DLC.
6. **Aceptar licencias dudosas:** rechazado; riesgo legal.

---

## 5. Consecuencias

**Positivas:**

- El servidor y el móvil comparten chunk IDs y metadatos, lo que facilita la paridad y la evaluación.
- El paquete DLC es verificable y reversible.
- La política de licencias es conservadora y auditable.
- El RAG pesado puede crecer sin afectar al APK.

**Negativas / trade-offs:**

- El corpus será más pequeño si se excluyen fuentes restrictivas.
- El pipeline Batch añade coste y latencia.
- La doble vectorización duplica almacenamiento.
- La revisión de licencias puede retrasar la publicación.
- El RAG ligero compite por RAM con el modelo de embeddings en 4 GB.

---

## 6. Preguntas abiertas

1. ¿Qué fuentes concretas cumplen la política de licencias? (#220)
2. ¿Qué modelo de embeddings ligero gana en calidad/tamaño? (#235/#223)
3. ¿Se adopta `sqlite-vec` o brute-force en el DLC? (#235/#237)
4. ¿Qué tamaño final tiene el RAG ligero? (#235)
5. ¿Se separará el DLC por especialidad? (#235)
6. ¿Qué golden set y revisión clínica se usarán? (#225)

---

## 7. Revisión de privacidad/licencias interna (cierre de #200)

- [ ] Política de licencias revisada.
- [ ] Registro de fuentes obligatorio.
- [ ] Pipeline sin datos de pacientes.
- [ ] Manifiesto y firma definidos.
- [ ] Paridad dual definida.
- [ ] Presupuesto de tamaño/RAM enlazado a #235.
- [ ] Revisión legal externa marcada como pendiente antes de producción.

---

## 8. Referencias

- [ADR 0005](0005-local-first-cifrado.md) — local-first.
- [ADR 0007](0007-telemetria-pii-free.md) — telemetría PII-free.
- [ADR 0008](0008-recorte-backend-mvp.md) — activación de IA de servidor.
- [ADR 0010](0010-ocr-on-device-y-mapeo-heuristico.md) — OCR on-device.
- [ADR 0017](0017-modelo-v2-paciente-fragmento-ancla.md) — modelo v2.
- [ADR 0018](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/247) — PWA/ZK; la PWA usa RAG server-side, no DLC.
- [ADR 0019](0019-ia-servidor-seudonimizada-tee-cuotas.md) — IA de servidor.
- Issues: #220, #221, #222, #223, #224, #225, #235, #236.
