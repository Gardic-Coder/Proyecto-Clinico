<!--
Título del PR: <tipo>(<scope>): <resumen en imperativo>
Ejemplos: feat(storage): CRUD de notas con SQLCipher · fix(deid): cédulas dictadas en pares
Guía completa: CONTRIBUTING.md
-->

## Qué cambia

<!-- 1–3 frases. Qué hace este PR, no cómo lo hace. -->

## Por qué

<!-- El problema que resuelve. Contexto que el reviewer no tiene. -->

Closes #

## Carril

<!-- Escribe el label real (lane/*); esta lista es para el reviewer. -->

- [ ] `lane/lead` · arquitectura, docs, contrato, repo
- [ ] `lane/backend` · API Go, auth, telemetría, infra
- [ ] `lane/app` · UI/UX Flutter, navegación, pantallas
- [ ] `lane/storage` · BD local cifrada, PDF, import/export
- [ ] `lane/ai` · IA on-device, servicio de IA, calculadoras

## Tipo de cambio

- [ ] Nueva funcionalidad (`type/feature`)
- [ ] Corrección (`bug`)
- [ ] Refactor (`type/refactor`)
- [ ] Infra / CI / release (`type/infra`)
- [ ] Tests / QA (`type/quality`)
- [ ] Documentación (`type/docs`)
- [ ] Diseño / UX (`type/design`)
- [ ] Spike / decisión (`type/decision`)

## Cómo probar

<!-- Comandos exactos. Si hay pasos manuales, dilos. -->

```bash
make test-go
make test-ai
make test-flutter
```

## Checklist

- [ ] La rama está rebasada sobre `origin/develop` y el PR apunta a `develop`.
- [ ] CI verde (`ci/required`).
- [ ] Tests nuevos o actualizados para el comportamiento que cambia.
- [ ] `go vet` / `ruff` / `flutter analyze` limpios en lo que toco.
- [ ] `make security` limpio y, si toco dependencias, lockfiles regenerados.
- [ ] Docs o ADR actualizados si cambia el comportamiento o una decisión.
- [ ] El diff no incluye secretos, tokens, rutas locales ni datos reales de pacientes.
- [ ] PR pequeño y de un solo carril (o justificado abajo).

## Privacidad (obligatorio)

- [ ] Este PR **no** envía PII ni texto clínico al servidor.
- [ ] Los datos clínicos siguen on-device y cifrados.
- [ ] Si toco DeID, adjunto evidencia de `make bench-deid-hard` con **0 fugas**.
- [ ] Si toco logs o telemetría, no hay identificadores de paciente en ellos.

## UI

<!-- Si hay cambios visuales: capturas antes/después. Si no aplica, "N/A". -->

## Release

<!-- Solo para PRs develop → master. Marca el bump esperado. -->

- [ ] `major` (rompe contrato, API o datos)
- [ ] `minor` (`feat:`)
- [ ] `patch` (resto)
- [ ] No aplica
