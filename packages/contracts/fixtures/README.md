# Fixtures Sintéticos de Desarrollo

Este directorio almacena conjuntos de datos **100 % ficticios** (sin PII real de pacientes) conformes a los contratos:

- `v1`: [`docs/adr/0006-modelo-plantilla-nota-campo.md`](../../../docs/adr/0006-modelo-plantilla-nota-campo.md).
- `v2`: [`docs/adr/0017-modelo-v2-paciente-fragmento-ancla.md`](../../../docs/adr/0017-modelo-v2-paciente-fragmento-ancla.md).

Fixtures canónicos:

- `template-v1-legacy.json` → migración v1 → v2.
- `template-v2-example.json` → anclas, layout y metadata de sync.
- `note-v2-example.json` → nota con `patient_id`/`encounter_id`.
- `note-fragment-example.json` → fragmento de libreta con procedencia, bbox y orden.

## Reglas de uso

1. **Solo local (tests y builds debug):** `dev-seed.json` se consume únicamente en pruebas automatizadas (`#15`, `#16`, `#17`, `#22`) y en builds de desarrollo (`kDebugMode` o `--dart-define=SEED_DEV_DATA=true`).
2. **Prohibido en APK release:** la compilación de producción (`#37`) **nunca** precarga notas ficticias (solo las plantillas semilla vacías de `#22`).
3. **Prohibido en el servidor:** ningún script ni endpoint envía estos registros al backend ([ADR 0005](../../../docs/adr/0005-local-first-cifrado.md)).
4. **Validado en CI:** el job `Infra y Scripts` verifica la sintaxis JSON y ejecuta `packages/contracts/validate_schemas.py` contra los JSON Schemas v1/v2.
