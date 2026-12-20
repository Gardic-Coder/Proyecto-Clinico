# ADR 0021 — ML Kit Entity Extraction **no** se usa como tercera capa del filtro PII

> **Estado:** Aceptado · **Fecha:** 2026-12-06 · **Issue:** [#209](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/209) (E2-01)
>
> **Decisión:** **no-go**. `google_mlkit_entity_extraction` no se incorpora al
> filtro PII de MedNexo. El filtro se queda con capa 1 (datos del paciente),
> capa 2 (regex/deterministas) y la segunda puerta del servidor (#229), con
> *fail-closed*.

## Contexto

El [ADR 0003](0003-anonimizacion-tres-puertas.md) define tres puertas de
anonimización. La #209 evaluó si ML Kit Entity Extraction podía ser la tercera
capa on-device en español, con un presupuesto de 4 GB de RAM y funcionamiento
100 % offline. La replanificación PWA ([ADR 0018](0018-pwa-ios-nube-zero-knowledge.md))
añadió un requisito: la PWA no puede ejecutar ML Kit y necesita un fallback
propio (#229).

## Opciones evaluadas

| Opción | Cobertura PII en español | Plataformas | Coste | Veredicto |
|---|---|---|---|---|
| A. ML Kit Entity Extraction (capa 3) | Solo `address`, `dateTime`, `email` y `phone` | Android/iOS; **no web** | +5,6 MB APK Android, +10,7 MB iOS, modelo ≈700 KB por idioma | **No-go** |
| B. Capa 1 + capa 2 + segunda puerta servidor | Todos los tipos del corpus con recall 1,0 | Android/iOS/web | 0 MB | **Elegida** |
| C. NER ligero alternativo (ONNX) | Potencial, sin modelo validado | Depende del runtime de Épica 6 | Modelo y RAM por medir | Diferido a Épica 6 |

## Motivos del no-go

1. **La API no detecta las entidades que más importan.** Su catálogo cerrado
   no incluye nombres de persona, organizaciones, documentos nacionales
   (cédula/RIF) ni números de historia clínica. En el corpus del proyecto,
   esos tipos son **1.162 de 2.040 spans (56,96 %)**: aunque la inferencia fuese
   perfecta, el techo de recall global sería **0,4304**.
2. **Los tipos que sí cubre ya están resueltos.** `DIRECCION`, `FECHA`, `EMAIL` y
   `TELEFONO` ya los detecta la capa 2 determinista con 0 fugas en
   `make bench-deid` y `make bench-deid-hard`. Añadir ML Kit no reduce fugas;
   solo añade una dependencia beta.
3. **No sirve para la PWA.** El plugin es Android/iOS y ML Kit no tiene runtime
   web, así que el flujo web necesitaría el fallback de todos modos. Mantener
   dos pipelines distintos contradice la paridad de plataformas del ADR 0018.
4. **Coste y riesgo desproporcionados.** API en beta, sin SLA ni política de
   deprecación, con cambios incompatibles posibles; +5,6 MB en Android y
   +10,7 MB en iOS, más una descarga de modelo por idioma.
5. **El dictado hablado no se resuelve con la API.** La capa 2 ya normaliza
   números dictados (dígito a dígito, en pares, en tríos) antes de detectar
   teléfonos y cédulas; ML Kit vería la transcripción literal.

## Consecuencias

- `google_mlkit_entity_extraction` **no** se añade a las dependencias de
  producción. Solo queda un arnés de integración de desarrollo para reproducir
  la medición si se reconsidera la decisión.
- El fallback web queda definido: capa 1 + capa 2 + segunda puerta del servidor
  (#229). Si una capa no puede ejecutarse, la llamada remota se bloquea.
- Un NER on-device alternativo solo se evaluará dentro de la Épica 6 (runtime
  ONNX, #237) con presupuesto de RAM y corpus propio. No es requisito del MVP.
- El informe reproducible vive en
  [`docs/mlkit-entity-extraction-spike.md`](../mlkit-entity-extraction-spike.md)
  y el cálculo de cobertura en `bench/mlkit_entity_coverage.py`.
