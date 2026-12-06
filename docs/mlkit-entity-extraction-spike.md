# Spike #209 — ML Kit Entity Extraction en español para el filtro PII

> **Resultado: no-go.** Se documenta en el
> [ADR 0021](adr/0021-mlkit-entity-extraction-pii.md). Este informe conserva la
> evidencia, el método y el arnés para reproducir la medición.
>
> **Fecha:** 2026-12-06 · **Issue:** [#209](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/209) (E2-01)
> **Timebox:** 6 h · **Decisión:** no incorporar `google_mlkit_entity_extraction`.

## 1. Pregunta y criterio

¿Puede `google_mlkit_entity_extraction` (ML Kit Entity Extraction) ser la tercera
capa del filtro PII en texto clínico español, 100 % offline, con un coste de
tamaño/RAM aceptable en 4 GB y sin degradar la PWA?

Criterio de éxito: cubrir los tipos PII del corpus (nombres, apellidos
compuestos, cédulas, historia clínica, teléfonos, direcciones, correos y fechas)
sin fugas y sin romper el flujo *fail-closed*.

## 2. Qué ofrece realmente la API

Catálogo cerrado de 11 entidades
([documentación oficial](https://developers.google.com/ml-kit/language/entity-extraction),
consultada 2026-12-06):

| Entidad ML Kit | Ejemplo | ¿Aporta al PII clínico? |
|---|---|---|
| `address` | 350 third street, Cambridge MA | Sí (`DIRECCION`), ya cubierto por regex |
| `dateTime` | 2019/09/29, mañana a las 18:00 | Sí (`FECHA`), ya cubierto por regex |
| `email` | persona@example.com | Sí (`EMAIL`), ya cubierto por regex |
| `phone` | (555) 225-3556 | Sí (`TELEFONO`), ya cubierto por regex y números dictados |
| `flightNumber` | LX37 | No |
| `iban` | CH52 0483 … | No (no es una cédula) |
| `isbn` | 978-1101904190 | No |
| `money` | 25 USD | No (dato clínico/financiero, no identidad) |
| `paymentCard` | 4111 1111 1111 1111 | No |
| `trackingNumber` | 1Z204E… | No |
| `url` | www.google.com | No |

**No existe** un tipo para `PERSON`, organización, documento nacional
(cédula/RIF) ni número de historia clínica. La API prioriza precisión sobre
recall y está en **beta**, sin SLA ni política de deprecación.

### Matriz por plataforma

| Plataforma | ¿Disponible? | Instalación | Impacto |
|---|---|---|---|
| Android | Sí (API 21+) | Modelo dinámico por idioma | Hasta **~5,6 MB** de APK ([guía Android](https://developers.google.com/ml-kit/language/entity-extraction/android)) + **~700 KB** de modelo descargado ([blog de lanzamiento](https://developers.googleblog.com/announcing-the-newest-addition-to-mlkit-entity-extraction)) |
| iOS | Sí (64 bits, iOS 15+) | Modelo dinámico | **10,7 MB** de *footprint* ([guía iOS](https://developers.google.com/ml-kit/language/entity-extraction/ios)) |
| Web / PWA | **No** | — | ML Kit no tiene runtime web; el plugin Flutter solo soporta Android/iOS |

## 3. Cobertura sobre el corpus del proyecto

Script reproducible: [`bench/mlkit_entity_coverage.py`](../bench/mlkit_entity_coverage.py)
(`make bench-mlkit-entity`). Calcula el **techo de recall**: qué porcentaje de
los spans del ground truth podría detectar la API si su inferencia fuese
perfecta. Si el techo es < 1, la API no puede cumplir sola el objetivo de 0
fugas, por buena que sea su precisión.

Corpus: 296 casos y 2.040 spans → 254 narrativas, 40 OCR/tabla, 1 tabla y
1 dictado, combinando `bench/fixtures/deid` (generado por `make bench-dataset`),
`bench/fixtures/deid_hard` y `bench/fixtures/mlkit_entity`.

### Por tipo de entidad

| Tipo PII | Spans GT | Cubiertos por ML Kit | Techo de recall | Entidad ML Kit |
|---|---:|---:|---:|---|
| PERSON | 655 | 0 | 0,0000 | — |
| ORG | 263 | 0 | 0,0000 | — |
| CEDULA | 199 | 0 | 0,0000 | — |
| ID (historia) | 44 | 0 | 0,0000 | — |
| LOC | 1 | 0 | 0,0000 | — |
| DIRECCION | 191 | 191 | 1,0000 | `address` |
| FECHA | 230 | 230 | 1,0000 | `dateTime` |
| EMAIL | 190 | 190 | 1,0000 | `email` |
| TELEFONO | 267 | 267 | 1,0000 | `phone` |
| **Total** | **2.040** | **878** | **0,4304** | |

### Por slice

| Slice | Casos | Spans GT | Cubiertos | Techo de recall |
|---|---:|---:|---:|---:|
| Narrativa | 254 | 1.594 | 676 | 0,4241 |
| OCR/tabla | 40 | 440 | 200 | 0,4545 |
| Tabla | 1 | 3 | 1 | 0,3333 |
| Dictado | 1 | 3 | 1 | 0,3333 |

**Lectura:** el 56,96 % de los identificadores del corpus (nombres,
organizaciones, cédulas e historias) es invisible para la API. El único valor
que aportaría sería refinar tipos que la capa 2 ya detecta con recall 1,0 en
`make bench-deid` y `make bench-deid-hard`. El dictado empeora el panorama:
los números hablados («cero cuatro uno cuatro…») requieren la normalización
determinista que ya hace `LocalDeid`.

## 4. Tamaño y latencia

| Medición | Resultado | Fuente |
|---|---|---|
| APK Android | hasta ~5,6 MB | Documentación oficial de ML Kit |
| *Footprint* iOS | 10,7 MB | Documentación oficial de ML Kit |
| Modelo de idioma | ~700 KB descargados la primera vez | Blog de lanzamiento de ML Kit |
| RAM en inferencia | No publicada; se suma al presupuesto del ADR 0004 | — |
| Latencia por nota | Arnés listo; **no ejecutado** | Ver §6 |

No se ejecutó la medición de latencia en hardware de gama media porque el
no-go se decide por **cobertura**, no por rendimiento: medir una API que no
puede ver el 57 % de las entidades no cambia la decisión. El arnés de §6 mide
p50/p95 y recall/precisión reales si el equipo reconsidera la tecnología.

## 5. Decisión y fallback

**No-go.** No se añade `google_mlkit_entity_extraction` a las dependencias de
producción. El filtro PII queda así:

1. **Capa 1 — paciente activo:** cruce directo/fuzzy con los datos en SQLite
   (#203, ya cerrada).
2. **Capa 2 — determinista:** regex de cédula/RIF, teléfono, correo, dirección,
   fechas e historia clínica, más normalización de números dictados
   (`LocalDeid`). Cubre los cuatro tipos que ML Kit aportaría.
3. **Segunda puerta — servidor (#229):** reescaneo independiente antes de
   cualquier llamada a IA. Es el fallback de la PWA, que no puede usar ML Kit.
4. **Fail-closed:** si una capa no puede ejecutarse, la llamada remota se
   bloquea; no hay degradación silenciosa.

Un NER ligero alternativo (ONNX) queda diferido a la Épica 6 (#237), donde ya
existe presupuesto de RAM y runtime; no es requisito del MVP ni de este spike.

## 6. Arnés de medición en dispositivo

`apps/mobile/integration_test/mlkit_entity_spike_test.dart` ejecuta la API real
en Android/iOS con los fixtures de `bench/fixtures/mlkit_entity`:

```bash
cd apps/mobile
flutter pub get
adb push ../bench/fixtures/mlkit_entity \
  /sdcard/Android/data/<applicationId>/files/spike-mlkit-entity
flutter test integration_test/mlkit_entity_spike_test.dart -d <device-id>
```

El test hace un *warmup* (descarga del modelo), mide p50/p95/máx por nota y
escribe `mlkit-entity-results.json` en el directorio de documentos de la app.
La dependencia `google_mlkit_entity_extraction` es **solo de desarrollo**; no
entra en el APK de producción.

## 7. Limitaciones

- La cobertura se calculó sobre el corpus sintético del proyecto, no sobre
  notas reales (no hay corpus clínico real disponible por privacidad).
- El techo de recall es una cota superior teórica; el recall real sería menor
  por falsos negativos de la API.
- La latencia y la RAM no se midieron en hardware físico; el arnés queda para
  una reevaluación futura.
- Las cifras de tamaño son las publicadas por Google; no se reconstruyó el APK
  porque el no-go no depende de unos megabytes de diferencia.
