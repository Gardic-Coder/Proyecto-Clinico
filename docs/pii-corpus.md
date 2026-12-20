# Corpus PII y pruebas de fuga (#214)

> Implementación del test: [`apps/mobile/test/ai/pii_corpus_test.dart`](../apps/mobile/test/ai/pii_corpus_test.dart).
> Generador: [`bench/gen_phi.py`](../bench/gen_phi.py).
> Filtro evaluado: [`apps/mobile/lib/ai/pii_filter.dart`](../apps/mobile/lib/ai/pii_filter.dart).

## 1. Objetivo

Prevenir regresiones del filtro PII con un corpus adversarial reproducible de
español clínico. El test falla si aparece **una sola fuga** o si el recall baja
de **0.98**. También falla si el corpus pierde slices, si aparecen falsos
positivos en dosis/unidades o si se rompe la separación del mapping.

## 2. Composición

`python3 bench/gen_phi.py` regenera el corpus de forma determinista (semilla
fija) y borra los JSON antiguos antes de escribir.

| Slice | Casos | Qué cubre |
|---|---:|---|
| `narrative` | 300 | Notas de ingreso, evolución y consulta con PII en prosa. |
| `table` | 100 | Reportes de laboratorio: PII en cabecera y cifras clínicas en el cuerpo. |
| `dictation` | 100 | Cédulas y teléfonos dictados dígito a dígito. |
| `ocr_text` | 40 | Texto OCR con ruido de reconocimiento. |
| **Positivos** | **540** | Se suman 33 casos held-out de `deid_hard` → **573 casos**. |
| `deid_negative` | 40 | Dosis, unidades y cifras que **no** deben redactarse. |

Tipos de PII del ground truth: `PERSON`, `CEDULA`, `TELEFONO`, `EMAIL`,
`DIRECCION`, `FECHA`, `ID`, `ORG` y `LOC`.

## 3. Métricas de aceptación

Ejecución local del 2026-12-06:

| Métrica | Resultado | Umbral |
|---|---:|---:|
| Casos positivos evaluados | 573 | ≥ 500 |
| Spans ground truth | 3.989 | — |
| Fugas | **0** | 0 |
| Recall | **1.0000** | ≥ 0.98 |
| Preservación clínica | **1.0000** (1008/1008) | 1.0 |
| Falsos positivos en negativos | **0/40** | 0 |

Desglose por tipo (0 fugas en todos):

| Tipo | GT | Fugas |
|---|---:|---:|
| CEDULA | 449 | 0 |
| DIRECCION | 444 | 0 |
| EMAIL | 443 | 0 |
| FECHA | 481 | 0 |
| ID | 44 | 0 |
| LOC | 1 | 0 |
| ORG | 443 | 0 |
| PERSON | 1.139 | 0 |
| TELEFONO | 545 | 0 |

La prueba de fugas compara el texto redactado con cada valor del ground truth
normalizado (minúsculas y sin tildes). Por eso no basta con tokenizar el tipo:
el valor original debe desaparecer del texto.

## 4. Cobertura más allá del texto narrativo

El test incluye:

- **RAG**: 20 notas narrativas enviadas por `PiiGateway` a un servidor simulado
  que rechaza cualquier valor del ground truth.
- **Media**: 10 casos OCR y 20 dictados, además de 20 tablas.
- **Restauración**: la respuesta del servidor se restaura con el mapping en RAM
  y debe ser idéntica al texto original.
- **Mapping aislado**: `pii_filter.dart` no importa `dart:io`, no usa
  `SharedPreferences`, `sqflite`, `Hive`, `print`, `debugPrint` ni ML Kit.
  Las entidades serializadas solo contienen tipo y conteo, nunca valores.
- **Plataformas**: el filtro es Dart puro; el job de CI compila la PWA después
  de ejecutar el corpus. Android, iOS y web comparten la misma capa
  determinista. La segunda puerta real del servidor sigue en #229.

## 5. Red-team

Los casos `deid_hard` son held-out escritos a mano. El corpus detectó estas
regresiones reales, ya corregidas:

| Caso | Fuga | Corrección |
|---|---|---|
| `nombre-lista` | `Luis Pérez` tras `Hijos:` | Contexto de nombres para hijos, acompañantes, familiares y cónyuge; el merge prefiere la cobertura más larga. |
| `direccion-sin-clave` | `Villa Clara, casa 12, Los Teques` | Contexto `reside/vive/domicilio/dirección`. |
| `nota-ingreso` | `Los Teques` tras `procedente de` | Regla `LOC` con contexto `procedente de`. |
| `aseguradora` | `Seguros La Previsora` | El contexto de organización acepta `seguro/seguros`. |
| `nota-ingreso` | `Jorge Ramos` tras `Acompañante:` | Contexto de acompañante en la detección de personas. |

Estos fallos no aparecían en el corpus sintético original: son la razón de
mantener la suite adversarial separada del generador.

## 6. CI

Job `pii-corpus` en `.github/workflows/ci.yml`:

1. Ejecuta `python3 bench/gen_phi.py`.
2. Falla si el corpus regenerado difiere del versionado (`git diff --exit-code`).
3. Ejecuta `flutter test test/ai/pii_corpus_test.dart`.
4. Compila `flutter build web --release` para detectar dependencias nativas.

El job forma parte de `ci/required`. Un cambio en `bench/**`, `apps/mobile/**`
o en el workflow lo dispara.

## 7. Reproducir

```bash
# Generar corpus determinista
python3 bench/gen_phi.py

# Atajo local: regenera y ejecuta el test
make bench-pii

# O manualmente
cd apps/mobile
flutter test test/ai/pii_corpus_test.dart
```

## 8. Límites

- El corpus es sintético; no sustituye una validación con notas reales
  anonimizadas y revisadas por especialistas.
- La segunda puerta real del servidor (#229) aún no está implementada; aquí se
  simula el rechazo de PII residual en el borde cliente.
- La ejecución del corpus en navegador/dispositivo físico queda cubierta por la
  compilación web y por la naturaleza Dart puro del filtro, pero no sustituye
  una prueba E2E en hardware real.
