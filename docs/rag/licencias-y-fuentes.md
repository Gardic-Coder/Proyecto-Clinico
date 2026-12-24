# Licencias y fuentes del corpus RAG

> **Aviso:** el release `v0.1.0` es **solo para evaluación interna**. Incluye fuentes
> `CC-BY-NC-SA` (no comercial) y tres libros propietarios. **No se puede publicar ni
> distribuir como producto comercial** sin re-curar el corpus con el perfil
> `production` y una revisión legal. Ver [ADR 0020](../adr/0020-rag-clinico-licencias-dlc.md).

Este documento replica el registro de atribuciones del pipeline
(`mednexo-ml/rag_artifacts/ATTRIBUTIONS.md` y `configs/rag/sources.yaml`) para que
los agentes del producto sepan qué se puede usar y qué no.

---

## 1. Estado legal del release `v0.1.0`

| Comprobación | Resultado |
| :--- | :--- |
| ¿Contiene PHI? | **No** (`contains_phi: false`). |
| ¿Todas las fuentes permiten uso comercial? | **No.** |
| ¿Se puede publicar el DLC tal cual? | **No.** Solo evaluación interna. |
| Gate del pipeline | `mednexo-ml rag sources --profile production` **falla** con el corpus actual. |
| Revisión legal externa | Pendiente antes de producción (ADR 0020). |

El pipeline ya implementa el gate: el perfil `production` rechaza cualquier fuente
cuyo `allowed_use` no sea `commercial_ok` o cuya licencia no esté en la lista
comercial. Para una versión comercial hay que excluir las fuentes marcadas abajo
como `non_commercial_only` o `internal_eval_only`, reconstruir chunks, vectores y
paquete, y volver a evaluar.

---

## 2. Fuentes por licencia

| `doc_id` | Título | Titular | Licencia | Uso permitido | Destino |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `cie10_catalogo` | CIE-10 en español | OMS / icdcode.info | `CC-BY-3.0-IGO` | `commercial_ok` | CIE-10 |
| `03_sandoval_m_24_29_2022` | Manejo clínico-terapéutico de la malaria grave | Bol. Venez. Infectol. | `CC-BY-4.0` | `commercial_ok` | móvil + servidor |
| `itadmin_journal_manager_dv_2_05_com5_ftn` | Comunicación clínica breve (DV-2-05) | Revista de acceso abierto | `CC-BY-4.0` | `commercial_ok` | móvil + servidor |
| `9275326002_spa` | Guía técnica clínica OPS/OMS | OPS/OMS | `CC-BY-NC-SA-3.0-IGO` | `non_commercial_only` | móvil + servidor |
| `9789275320884_spa` | Guía clínica OPS/OMS | OPS/OMS | `CC-BY-NC-SA-3.0-IGO` | `non_commercial_only` | móvil + servidor |
| `9789275324875_spa` | Guía clínica OPS/OMS | OPS/OMS | `CC-BY-NC-SA-3.0-IGO` | `non_commercial_only` | móvil + servidor |
| `9789275328699_spa` | Guía clínica OPS/OMS | OPS/OMS | `CC-BY-NC-SA-3.0-IGO` | `non_commercial_only` | móvil + servidor |
| `a95076_spa` | Documento técnico OMS | OMS | `CC-BY-NC-SA-3.0-IGO` | `non_commercial_only` | móvil + servidor |
| `ca_manual_estudiante_11_07` | Manual del estudiante AIEPI | OPS/OMS | `CC-BY-NC-SA-3.0-IGO` | `non_commercial_only` | móvil + servidor |
| `ca_quadros_procedimientos_11_07` | Cuadros de procedimientos AIEPI | OPS/OMS | `CC-BY-NC-SA-3.0-IGO` | `non_commercial_only` | móvil + servidor |
| `manual_de_procedimientos_para_la_vigilancia_y_el` | Manual de vigilancia epidemiológica | MS / OPS | `CC-BY-NC-SA-3.0-IGO` | `non_commercial_only` | móvil + servidor |
| `si_clinico1` | Síntesis clínica OPS/OMS — Módulo 1 | OPS/OMS | `CC-BY-NC-SA-3.0-IGO` | `non_commercial_only` | móvil + servidor |
| `si_clinico2` | Síntesis clínica OPS/OMS — Módulo 2 | OPS/OMS | `CC-BY-NC-SA-3.0-IGO` | `non_commercial_only` | móvil + servidor |
| `si_clinico3` | Síntesis clínica OPS/OMS — Módulo 3 | OPS/OMS | `CC-BY-NC-SA-3.0-IGO` | `non_commercial_only` | móvil + servidor |
| `who_mhp_hps_eml_2022_02_spa` | Lista Modelo OMS de Medicamentos Esenciales | OMS | `CC-BY-NC-SA-3.0-IGO` | `non_commercial_only` | móvil + servidor |
| `atls_10a_ed_manual_en_espanol` | ATLS 10.ª edición | American College of Surgeons | `PROPRIETARY` | `internal_eval_only` | móvil + servidor |
| `bates_guia_de_exploracion_fisica_e_historia_clinica_12a_edicion` | Bates 12.ª edición | Wolters Kluwer | `PROPRIETARY` | `internal_eval_only` | móvil + servidor |
| `farreras_rozman_medicina_interna_20a_ed_rozman_cardellach` | Farreras-Rozman 20.ª edición | Elsevier | `PROPRIETARY` | `internal_eval_only` | solo servidor |

Resumen:

- **Comercial compatible (3):** CIE-10, malaria grave y comunicación clínica breve.
- **No comercial (12):** guías y manuales OPS/OMS.
- **Propietario / solo evaluación interna (3):** ATLS, Bates y Farreras-Rozman.

---

## 3. Obligaciones de atribución

Para las fuentes que sí se publiquen:

- Cada chunk conserva `source_id`, título, licencia y URL de origen.
- La app muestra la atribución en “Acerca de” o en la ficha del RAG.
- Se publica un `ATTRIBUTIONS.md` con el release.
- Si una licencia exige share-alike (`CC-BY-SA`), se documenta cómo se comparte el
  RAG derivado.
- No se eliminan avisos de copyright ni marcas de agua de las fuentes.

---

## 4. Reglas de admisión (ADR 0020)

| Caso | Decisión |
| :--- | :--- |
| Dominio público / CC0 | Aceptar. |
| CC BY 4.0 | Aceptar con atribución. |
| CC BY-SA 4.0 | Aceptar solo si se cumple share-alike; revisar caso a caso. |
| OGL | Aceptar con atribución. |
| Permiso escrito | Aceptar si cubre uso comercial, embeddings y derivados. |
| CC BY-NC | **Rechazar** para producción. |
| CC BY-ND | **Rechazar** (no permite derivados). |
| Sin licencia / dudosa | **Rechazar** hasta aclarar. |
| Contenido con pacientes | **Rechazar siempre**. |

---

## 5. Qué debe hacer un agente antes de publicar

1. Ejecutar el gate del pipeline sobre el registro:
   ```bash
   cd mednexo-ml
   mednexo-ml rag sources --profile production --registry configs/sources.yaml
   ```
2. Si falla, **no** generar un release comercial: excluir las fuentes bloqueadas y
   reconstruir el corpus.
3. Actualizar `ATTRIBUTIONS.md` y este documento con el nuevo inventario.
4. Marcar la versión como `internal_eval_only` hasta que el gate pase y la revisión
   legal externa esté cerrada.
5. No copiar texto de fuentes propietarias a issues, PRs, logs ni telemetría.

---

## 6. Referencias

- [`configs/rag/sources.yaml`](../../configs/rag/sources.yaml) — registro `v0.1.0` (evaluación interna y rollback).
- [`configs/rag/sources.production.yaml`](../../configs/rag/sources.production.yaml) — registro comercial filtrado `v0.2.0` (`commercial_ok` únicamente, `#288`).
- [`ATTRIBUTIONS.production.md`](./ATTRIBUTIONS.production.md) — atribuciones comerciales generadas.
- [`docs/legal/rag-commercial-legal-review.md`](../legal/rag-commercial-legal-review.md) — checklist de revisión legal y publicación `v0.2.0`.
- [`configs/rag/rag.yaml`](../../configs/rag/rag.yaml) — configuración del pipeline.
- [ADR 0020](../adr/0020-rag-clinico-licencias-dlc.md) — política de licencias y DLC.
- [ADR 0022](../adr/0022-consolidacion-rag-y-artefactos-hf.md) — consolidación y descarga.
