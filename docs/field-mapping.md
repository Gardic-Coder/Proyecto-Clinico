# Mapeo heurístico texto → campos (#29)

> Implementación: [`apps/mobile/lib/ai/field_mapping.dart`](../apps/mobile/lib/ai/field_mapping.dart)
> y [`apps/mobile/lib/ai/heuristic_field_mapper.dart`](../apps/mobile/lib/ai/heuristic_field_mapper.dart).
> Tests: [`apps/mobile/test/ai/field_mapping_test.dart`](../apps/mobile/test/ai/field_mapping_test.dart).

## 1. Objetivo

Sugerir valores por campo a partir de fragmentos de una nota (manual, ASR u OCR),
con procedencia, confianza y marca de revisión. El mapeo es **local y
determinista**: funciona en Android, iOS y PWA sin modelos ni red.

## 2. Arquitectura

```text
NoteFragment[] ──► HeuristicFieldMapBackend ──► FieldMapResult
                         │
                         ├─ HeuristicFieldMapper (etiquetas, tipos, fechas,
                         │  números, negación, tablas)
                         └─ LocalDeid.detect (nombre, cédula, teléfono,
                            correo, dirección)
```

- `FieldMapRequest`: fragmentos + `TemplateVersion` + paciente opcional.
- `FieldMapBackend`: contrato común para heurístico, semántico local o servidor.
- `FieldMapCapability`: `heuristic`, `semanticLocal`, `server`.
- `FieldMapService`: selecciona el primer backend compatible; por defecto el
  heurístico y **nunca** uno de red salvo `allowNetwork: true`.
- `NoteFragmentService.suggestFields()` expone el mapeo sobre los fragmentos
  actuales de la libreta.

## 3. Mapeo por fragmentos

Los fragmentos se ordenan por `orderIndex`, se concatenan con saltos de línea y
se mapean conservando el offset global de cada uno. Cada sugerencia incluye:

- `fieldKey` y `value` tipado;
- `confidence` en `[0, 1]`;
- `strategy` (`label_match`, `key_match`, `clinical_abbr`, `identity_regex`, …);
- `fragmentId` y `sourceSpan` para auditar de qué fragmento salió;
- `needsReview` si `confidence < 0.70`.

Los fragmentos sin cobertura se devuelven en `unmappedFragments`.

## 4. Reglas clínicas

- **Invariante numérico**: nunca se inventan ni mutan dígitos. Solo se normaliza
  el separador decimal (`12,5 → 12.5`) y, en campos de conteo (`leucocitos`,
  `plaquetas`, unidades `/mm3`), el separador de miles (`7.800 → 7800`).
  El `sourceSpan.rawText` conserva el token original.
- **Fechas**: ISO, `dd/mm/aaaa`, `dd-mm-aaaa` y “15 de marzo de 2026” se
  normalizan a ISO.
- **Negación**: `afebril`, `sin disnea`, `niega náuseas`, `ausencia de` no
  generan valores positivos ni síntomas asociados.
- **Valores ausentes**: un campo sin evidencia no produce sugerencia.
- **Identidad**: nombre, cédula/documento, teléfono, correo y dirección se
  detectan con `LocalDeid.detect` cuando no hay una etiqueta explícita. Las
  coincidencias débiles de nombre quedan en `needsReview`.

## 5. Confianza

| Estrategia | Confianza típica |
|---|---:|
| Etiqueta exacta del campo | 0.93 |
| Alias / abreviatura clínica | 0.82–0.89 |
| Identificador por regex | 0.82–0.88 |
| Nombre por regex | 0.68 (needsReview) |

## 6. Resultados

Ejecución local del 2026-12-06:

| Métrica | Resultado | Criterio |
|---|---:|---:|
| F1 por campo (SOAP/Evolución) | **1.000** (19/19) | ≥ 0.85 |
| Cambios de dígitos | **0** | 0 |
| Falsos positivos de negación | **0** | 0 |
| Latencia p95 por nota | **1.59 ms** | < 10 ms |

La latencia se mide tras calentamiento JIT con una nota SOAP de 6 fragmentos.

## 7. Plataformas

- **Android/iOS/PWA**: el backend heurístico usa solo Dart puro.
- **PWA**: no importa `dart:io`, `Platform` ni ML Kit.
- **Fallback futuro**: `#216` puede implementar `FieldMapBackend` para el
  clasificador semántico; `#230` podrá implementar el backend de servidor con
  texto ya seudonimizado por `#210`.

## 8. Verificación

```bash
cd apps/mobile
flutter analyze
flutter test test/ai/field_mapping_test.dart
flutter test
flutter build web --release
```

## 9. Límites

- El heurístico no sustituye al clasificador semántico: cubre etiquetas,
  formatos y patrones frecuentes del MVP.
- La detección de nombres sin contexto (“Paciente:”, “Mi nombre es”) es
  conservadora y puede quedar en revisión.
- El mapeo de tablas de laboratorio asume el formato `analito | valor | unidad |
  referencia` o columnas separadas por espacios.
