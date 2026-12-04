# ADR 0011 — Motor Declarativo de Calculadoras (Contrato JSON `v1`)

- **Estado:** Aceptado (MVP — Olas 1 a 4)
- **Issue:** [#18](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/18) (`#74` y `#75`)
- **Desbloquea:** `#21` (UI dinámica de calculadoras), `#25` (catálogo inicial de 7 calculadoras clínicas), `#43` (validación clínica de fórmulas) y futuras calculadoras personalizadas creadas/compartidas por usuarios.

---

## 1. Contexto

MedNexo necesita un motor de calculadoras offline que cumpla simultáneamente dos metas de producto:

1. **Catálogo oficial escalable sin tocar la UI ni el motor (`#25`):** agregar una calculadora oficial nueva debe reducirse a añadir un archivo `.json` declarativo y sus tests de referencia.
2. **Calculadoras personalizadas de usuario:** cualquier profesional o estudiante podrá crear, guardar, importar o compartir sus propias fórmulas matemáticas/clínicas usando exactamente el **mismo formato JSON** y el **mismo motor** que las calculadoras oficiales.

Además, el catálogo inicial (`#25`) exige cubrir no solo aritmética básica (IMC, superficie corporal), sino también pasos encadenados y condicionales (**CKD-EPI 2021**, **Cockcroft-Gault**), conversiones bioquímicas específicas por analito (`mg/dL ↔ µmol/L`, `mg/dL ↔ mmol/L`), dosis con tope opcional (`mg/kg`), fechas calendario sin deriva horaria (**Edad Gestacional FUM/Naegele**) y scores clínicos (Glasgow, CURB-65, etc.).

---

## 2. Decisión

Se adopta un **motor declarativo 100 % basado en JSON (`contract_version: 1`)** implementado en Dart puro bajo `apps/mobile/lib/calculators/` (cero dependencias externas, 100 % offline, determinista y seguro):

### 2.1 Componentes del Motor

| Capa | Ruta | Responsabilidad |
|---|---|---|
| **Expresiones** | `lib/calculators/expression/` | Lexer, parser descendente recursivo, AST con introspección estática y evaluador seguro con evaluación perezosa (`&&`, `||`, `if`), límites de longitud (`1024` chars), profundidad (`32`) y operaciones (`1000`), y rechazo de `NaN`/`Infinity`. |
| **Unidades** | `lib/calculators/units/unit_registry.dart` | Conversiones lineales, afines (`°C ↔ °F ↔ K`), bioquímicas separadas por analito (`creatinine`, `glucose`, `electrolyte`, `calcium`, `bilirubin`, `cholesterol`, `hemoglobin`, `urea_bun`) y `custom_units` inline para calculadoras personalizadas. |
| **Redondeo** | `lib/calculators/rounding/rounding_policy.dart` | Modos `half_up`, `half_even`, `floor`, `ceil`, `truncate`, compensación de ruido IEEE-754 (`1.005 → 1.01`) y normalización de `-0.0`. |
| **Modelos** | `lib/calculators/models/` | `CalculatorDefinition` (`fromJson`/`toJson` completo) y `CalculationResult` (salidas, pasos, conversiones de unidad, errores por campo y alertas suaves). |
| **Validador** | `lib/calculators/validation/calculator_validator.dart` | Validación estática de esquema, claves únicas, unidades, rangos, funciones whitelisted, aridad y referencias de variables sin ciclos ni referencias hacia adelante. |
| **Motor** | `lib/calculators/engine/calculator_engine.dart` | Normalización de entradas → conversión a unidad canónica → validación de rangos (con mensajes convertidos a la unidad elegida por el usuario) → alertas suaves → evaluación de `steps` → evaluación y redondeo de `outputs` → `interpretations`. |
| **Registro** | `lib/calculators/registry/` | `AssetCalculatorSource` (auto-descubrimiento de `assets/calculators/*.json` vía `AssetManifest`), `CalculatorStore` desacoplado (`MemoryCalculatorStore` en `#18`, listo para Drift/SQLCipher en `#15`), protección de IDs oficiales, búsqueda insensible a tildes e import/export JSON. |

### 2.2 Lenguaje de Fórmulas Seguro (Whitelist)

- **Tipos:** `NumberValue`, `BoolValue`, `StringValue`, `DateValue` (UTC medianoche `YYYY-MM-DD`, sin deriva DST) y `NullValue`.
- **Operadores (precedencia ascendente):** `||` → `&&` → `== !=` → `< <= > >=` → `+ -` → `* / %` → unarios `- + !` → `^` (asociativo a la derecha: `-2^2 == -4`, `2^-3 == 0.125`, `2^3^2 == 512`).
- **Constantes:** `PI`, `E`.
- **Funciones whitelisted:**
  - Control / tipos: `if(cond, a, b)` *(perezoso)*, `coalesce(a, b, ...)`, `is_set(x)`, `num(x)` *(convierte `boolean` a `1/0` y `select` a su `score` numérico)*.
  - Matemáticas: `abs`, `sqrt`, `pow`, `min`, `max`, `clamp`, `round(x, [dec])`, `floor`, `ceil`, `trunc`, `mod`, `ln`, `log10`, `exp`, `sign`.
  - Fechas: `days_between(inicio, fin)`, `add_days(fecha, dias)`, `years_between(nacimiento, referencia)`, `today()`.

### 2.3 Coherencia Visual en Interpretaciones

Las reglas `interpretations[]` evalúan la variable especial `value` usando el **valor ya redondeado** de la salida numérica (el mismo que se muestra al clínico en pantalla), evitando contradicciones visuales como mostrar `25.0 kg/m²` etiquetado como `Peso normal`.

---

## 3. Cómo Agregar una Calculadora Nueva

### Calculadora oficial (`#25` y futuras ampliaciones)
1. Crear un único archivo JSON en `apps/mobile/assets/calculators/<id>.json` con `contract_version: 1` (ver [`apps/mobile/assets/calculators/imc.json`](../../apps/mobile/assets/calculators/imc.json) como referencia).
2. Añadir tests con valores clínicos de referencia en `apps/mobile/test/calculators/`.

`AssetCalculatorSource` descubre automáticamente cualquier `.json` en `assets/calculators/` mediante `AssetManifest`: **no requiere modificar código Dart ni pantallas de UI**.

### Calculadora personalizada de usuario
1. Construir o importar un `CalculatorDefinition` en el mismo formato JSON (`origin: "user"`).
2. Llamar a `registry.importUserCalculatorFromJson(json)` o `registry.registerUserCalculator(def)`: `CalculatorValidator` compila y valida todas las fórmulas antes de guardar.

---

## 4. Consecuencias

- **Positivas:**
  - Un único motor sirve tanto al catálogo oficial como a las calculadoras creadas por usuarios.
  - Cero dependencias de terceros, cero `eval` inseguro, 100 % ejecutable offline y auditable en `flutter test`.
  - `CalculatorStore` queda desacoplado de la base de datos: conectar Drift + SQLCipher (`#15`) solo requiere implementar 3 métodos (`loadUserCalculators`, `saveUserCalculator`, `deleteUserCalculator`).
- **Trade-offs:**
  - Las expresiones no admiten bucles ni recursión definida por el usuario de forma deliberada, garantizando terminación acotada y predecible en cualquier dispositivo móvil.
