# Configs de integración del RAG

Estos archivos son una **copia de integración** de los configs del pipeline
(`mednexo-ml/configs/`, commit `f516347`). Sirven para que los agentes del producto
tengan a mano las anclas, los casos de prueba y los golden sets sin abrir el repo de
ML. El pipeline sigue usando los originales.

| Archivo | Para qué sirve |
| :--- | :--- |
| `field_anchors_v1.yaml` | 8 anclas por sección clínica para el mapeo semántico de campos (40 vectores con prefijo `query:`). |
| `field_mapping_test_cases.jsonl` | Casos con sección esperada y vitales para validar el mapeo (objetivo: Accuracy ≥ 96 %, F1 ≥ 96 %). |
| `eval_golden.jsonl` | Golden set de preguntas clínicas, documentos esperados y citas para el gate del RAG. |
| `cie10_suggestion_cases.jsonl` | Casos de sugerencia CIE-10 con negaciones y códigos esperados. |
| `sources.yaml` | Registro de fuentes con licencia, `allowed_use`, destino y SHA-256. |
| `rag.yaml` | Configuración base del pipeline (chunking, curación, embeddings y release). |

## Reglas

- **No editar aquí** para cambiar el pipeline: cambia el original en `mednexo-ml` y
  vuelve a copiar.
- Si cambia un umbral o una ancla, actualiza también
  [`docs/rag/guia-integracion-offline.md`](../../docs/rag/guia-integracion-offline.md)
  y el commit de origen de la cabecera.
- `sources.yaml` es la fuente de verdad de licencias; antes de publicar, valida con
  el perfil `production` (ver
  [`docs/rag/licencias-y-fuentes.md`](../../docs/rag/licencias-y-fuentes.md)).
- No añadir datos de pacientes ni textos de fuentes propietarias a estos fixtures.

## Sincronizar

```bash
cp ../mednexo-ml/configs/field_anchors_v1.yaml configs/rag/
cp ../mednexo-ml/configs/field_mapping_test_cases.jsonl configs/rag/
cp ../mednexo-ml/configs/eval_golden.jsonl configs/rag/
cp ../mednexo-ml/configs/cie10_suggestion_cases.jsonl configs/rag/
cp ../mednexo-ml/configs/sources.yaml configs/rag/
cp ../mednexo-ml/configs/rag.yaml configs/rag/
make rag-check
```
