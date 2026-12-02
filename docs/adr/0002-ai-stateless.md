# ADR 0002 — Servicio de IA stateless

> **Estado en MVP:** En pausa (módulo dormido). El MVP sigue el pivote local-first estricto definido en el [ADR 0005](0005-local-first-cifrado.md); este ADR vuelve a aplicar si se reactiva la IA en servidor en etapas post-MVP.

## Decisión

El servicio Python no accede a Postgres, Redis ni MinIO. Recibe bytes, devuelve JSON.
Go es el único dueño de la persistencia y de la cola.

## Motivos

- Permite mover el servicio a otro host o escalarlo sin migrar datos clínicos.
- El presupuesto de RAM y el ciclo de vida de los modelos quedan aislados del backend.
- Facilita auditar qué información entra al módulo de IA: solo lo que Go decide enviar.

## Consecuencias

- Los jobs largos se orquestan en Go (asynq), no en Python.
- El progreso fino (por segmento) requiere que Go divida el audio o que Python exponga SSE;
  en fase 1 solo hay estados `queued/processing/done/failed`.
