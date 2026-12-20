# ADR 0001 — Monorepo

- **Estado:** Aceptado

## Decisión

Un solo repositorio con `apps/api` (Go), `apps/mobile` (Flutter), `services/ai` (Python) e
`infra/` (compose y Dockerfiles).

## Motivos

- El contrato Go↔Python evoluciona rápido en fase 1; un solo PR puede tocar ambos lados.
- Compose y CI comparten versiones y configuración.
- Los catálogos (`packages/`) serán fuente única de verdad para fórmulas y analitos en fase 2.

## Consecuencias

- CI debe filtrar por rutas para no ejecutar todo en cada cambio.
- El versionado es único para todo el sistema en fase 1; si un servicio necesita releases
  independientes, se separa en fase 3.
