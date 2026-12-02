# Fixtures Sintéticos de Desarrollo

Este directorio almacena conjuntos de datos **100 % ficticios** (sin PII real de pacientes) conformes al contrato `v1` definido en [`docs/adr/0006-modelo-plantilla-nota-campo.md`](../../../docs/adr/0006-modelo-plantilla-nota-campo.md).

## Reglas de uso

1. **Solo local (tests y builds debug):** `dev-seed.json` se consume únicamente en pruebas automatizadas (`#15`, `#16`, `#17`, `#22`) y en builds de desarrollo (`kDebugMode` o `--dart-define=SEED_DEV_DATA=true`).
2. **Prohibido en APK release:** la compilación de producción (`#37`) **nunca** precarga notas ficticias (solo las plantillas semilla vacías de `#22`).
3. **Prohibido en el servidor:** ningún script ni endpoint envía estos registros al backend ([ADR 0005](../../../docs/adr/0005-local-first-cifrado.md)).
4. **Validado en CI:** el job `Infra y Scripts` verifica automáticamente que todo `.json` en esta carpeta sea válido.
