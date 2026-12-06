# ADR 0009 — Elección de BD Local Cifrada (`Drift + SQLite3MultipleCiphers` vs `Isar`)

- **Estado:** Aceptado (MVP — Olas 0 a 4)
- **Issue:** [#8](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/8) (`0.7`)
- **Depende de:** [ADR 0005](0005-local-first-cifrado.md), [ADR 0006](0006-modelo-plantilla-nota-campo.md)
- **Desbloquea:** `#15` (`BD local cifrada, modelos y migraciones`), `#16` (`CRUD y búsqueda de notas`), `#37` (`verificación 16 KB`), `#39` (`backup/restore`), `#40` (`borrar datos`)

---

## 1. Contexto

El [ADR 0005](0005-local-first-cifrado.md) establece requisitos no negociables para el almacenamiento local de datos clínicos en MedNexo:
1. Cifrado completo en reposo de datos e índices (cero metadatos clínicos ni índices de búsqueda en texto plano en disco).
2. Clave DEK aleatoria de 256 bits custodiada en **Android Keystore** (`flutter_secure_storage`), independiente de la contraseña de la cuenta.
3. Migraciones versionadas transaccionales sin pérdida de datos al actualizar la APK.
4. Compatibilidad con nuestro stack real: **Flutter `3.44.6`**, **Dart `^3.12.2`**, **AGP `9.0.1`** y **páginas de memoria de 16 KB en Android 15+** (`#37`).

El spike `#8` evaluó las dos familias candidatas propuestas en el backlog —**Drift + SQLite cifrado** vs **Isar**— y verificó el estado actualizado del ecosistema Flutter en 2026.

---

## 2. Hallazgos del Spike

### 2.1 Evolución crítica en el ecosistema Drift: `sqlcipher_flutter_libs` (EOL) → `SQLite3MultipleCiphers` (`sqlite3mc`)

- El paquete tradicional `sqlcipher_flutter_libs` llegó a **End-of-Life (`0.7.0+eol`)**, presenta conflictos con `drift_flutter` (`sqlite3_flutter_libs`) y añade riesgo de alineación binaria frente a páginas de **16 KB** en Android 15+ y **AGP 9.0.1**.
- A partir de **Drift `2.32+`** y **`sqlite3` `3.x`**, la vía oficial soportada por Drift es **`SQLite3MultipleCiphers` (`sqlite3mc`) mediante Dart build hooks** configurados directamente en `apps/mobile/pubspec.yaml`:
  ```yaml
  hooks:
    user_defines:
      sqlite3:
        source: sqlite3mc
  ```
- `sqlite3mc` soporta de forma nativa el esquema estándar **SQLCipher v4** (`PRAGMA cipher = 'sqlcipher'; PRAGMA legacy = 4;` → AES-256-CBC + HMAC-SHA512), alinea los binarios mediante los toolchains NDK modernos y **funciona de forma nativa en `flutter test` sobre Linux/CI** sin librerías externas del sistema.

### 2.2 Evaluación de `Isar` (`isar` v3 / forks comunitarios `isar_db`)

- **Descalificador de seguridad (cifrado):** ni `isar` v3 oficial ni los forks comunitarios (`isar_db`) ofrecen cifrado nativo completo de base de datos ni de índices. Implementar cifrado manual campo-a-campo en Dart:
  - Rompe la búsqueda de texto en notas (`#16`) o obliga a descifrar toda la colección en memoria.
  - Expone metadatos/índices en claro en disco, incumpliendo el [ADR 0005](0005-local-first-cifrado.md) §2.2.
  - Introduce lógica criptográfica propia difícil de auditar.
- **Riesgo de mantenimiento:** el repositorio oficial `isar/isar` está detenido (sin soporte para AGP 9 ni páginas de 16 KB). Depender de un fork comunitario no oficial para almacenamiento clínico eleva el riesgo operativo a mediano plazo.

### 2.3 Matriz Comparativa

| Criterio | **Drift + `sqlite3mc` (SQLCipher v4)** *(Elegida)* | Drift + `sqlcipher_flutter_libs` *(Descartada)* | Isar / `isar_db` *(Descartada)* |
|---|---|---|---|
| **Cifrado completo (datos + índices)** | **Sí** (SQLCipher v4: AES-256-CBC + HMAC-SHA512) | Sí (SQLCipher) | **No** (solo DIY por campo; índices en claro) |
| **Búsqueda de texto (`#16`)** | **FTS5 nativo dentro del archivo cifrado** | FTS5 nativo | Incompatible con cifrado manual por campo |
| **Migraciones (`#15`)** | **Transaccionales declarativas (`schemaVersion` + `MigrationStrategy`)** | Igual | NoSQL manual sin DDL transaccional |
| **Flutter 3.44 / AGP 9 / 16 KB (`#37`)** | **Sí** (Dart build hooks oficiales `sqlite3` v3) | **No / EOL** (`0.7.0+eol`) | Oficial roto; fork comunitario sin cifrado |
| **Backup portable `.mnx` (`#39`)** | **Sencillo** (snapshot SQLite único o export JSON) | Igual | Complejo y sin cifrado nativo |
| **Tests reales de cifrado en CI Linux** | **Sí** (`flutter test` en ~2 s) | Complejo | No aplica |
| **Esfuerzo de implementación** | **Bajo–Medio** (SQL estándar + API tipada Drift) | Alto (parches nativos EOL) | Alto (cifrado + búsqueda DIY) |

---

## 3. Decisión

Se adopta **`Drift` (`^2.32.0`, resuelto `2.35.4`) + `sqlite3` (`^3.0.0`, resuelto `3.5.2`) con `SQLite3MultipleCiphers` (`source: sqlite3mc`) en modo explícito SQLCipher v4** como motor único de persistencia local cifrada para MedNexo.

### Configuración Obligatoria de Apertura (para `#15`)

En el callback `setup` de `NativeDatabase` (ejecutado antes de cualquier lectura o migración):

```dart
rawDb.execute("PRAGMA cipher = 'sqlcipher';");
rawDb.execute('PRAGMA legacy = 4;');
rawDb.execute("PRAGMA key = \"x'$dekHex64'\";");
```

Donde `dekHex64` es la DEK aleatoria de 256 bits (64 dígitos hexadecimales) generada por `CSPRNG` y custodiada en **Android Keystore** vía `flutter_secure_storage` ([ADR 0005](0005-local-first-cifrado.md)).

---

## 4. Evidencia del Spike Ejecutable

Implementada y verificada en [`apps/mobile/test/storage/encrypted_db_spike_test.dart`](../../apps/mobile/test/storage/encrypted_db_spike_test.dart) (ejecutada con Flutter `3.44.6`, `drift 2.35.4`, `sqlite3 3.5.2`):

1. **Resolución de dependencias:** `flutter pub get` resolvió `drift 2.35.4`, `sqlite3 3.5.2`, `hooks 2.0.2` y `native_toolchain_c 0.19.2` con **0 conflictos** frente a `sherpa_onnx`, `google_mlkit_document_scanner`, `file_picker` y `record`.
2. **Cifrado SQLCipher v4 real en disco + FTS5:**
   - `PRAGMA cipher;` confirmó `'sqlcipher'` y `PRAGMA legacy;` confirmó `'4'`.
   - Consulta `FTS5 MATCH` devolvió el registro clínico esperado dentro de la BD cifrada.
   - Inspección de bytes crudos en disco confirmó ausencia total de cabecera `SQLite format 3` y ausencia de cualquier cadena clínica o término indexado por FTS5.
3. **Control estricto de clave:** apertura sin clave y con DEK errónea lanzaron `SqliteException`; apertura con DEK válida recuperó los datos íntegros.
4. **Migración transaccional `v1 → v2`:** `MigrationStrategy.onUpgrade` añadió la columna `status` preservando las filas previas y manteniendo el cifrado en disco.
5. **Rendimiento en tests:** `flutter analyze` **0 avisos** (`1.7 s`); suite `encrypted_db_spike_test.dart` completa en **~2 s**.

---

## 5. Consecuencias y Siguientes Pasos (`#15`)

- **Positivas:**
  - Cumple todos los requisitos criptográficos del [ADR 0005](0005-local-first-cifrado.md) y el modelo lógico del [ADR 0006](0006-modelo-plantilla-nota-campo.md) con un solo archivo cifrado.
  - Elimina el riesgo de depender de `sqlcipher_flutter_libs` (EOL) o de forks comunitarios sin cifrado.
  - Permite auditar el cifrado en cada PR directamente en CI (`flutter test`).
- **Pendiente para `#15` (`lane/storage`):**
  - Añadir `flutter_secure_storage` para custodia de DEK en Android Keystore y migrar tokens de sesión.
  - Definir tablas Drift completas (`Template`, `TemplateVersion`, `Note`, `NoteFieldValue`, `notes_fts`) + `drift_dev`/`build_runner` si se opta por código generado.
  - Configurar `android:allowBackup="false"`, `data_extraction_rules.xml` y `backup_rules.xml` en Android.
  - Verificar alineación **16 KB** de las `.so` resultantes en la APK/AAB release (`#37`).
