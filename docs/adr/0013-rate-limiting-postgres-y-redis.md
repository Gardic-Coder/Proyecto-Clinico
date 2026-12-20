# ADR 0013 — Rate limiting compartido: Postgres ahora, Redis como evolución

- **Estado:** Aceptado (Postgres) / Recomendación abierta (Redis)
- **Fecha:** 2026-12-05
- **Contexto:** Issue #123 (SEC-02, Ola 2.5), auditoría externa CWE-307/CWE-290
- **Relacionado:** [ADR 0004](0004-presupuesto-ram.md), [ADR 0008](0008-recorte-backend-mvp.md)

## Contexto

La Ola 2.5 exige que el rate limiting de autenticación no dependa de estado
local del proceso: con varias réplicas, un atacante puede multiplicar los
intentos repartiéndolos entre instancias. El despliegue actual (`compose.prod.yaml`)
solo ejecuta `api`, `postgres` y `cloudflared` en una VPS con presupuesto de
RAM ajustado (ADR 0004), y el MVP mantiene la IA de servidor dormida (ADR 0008).

Opciones evaluadas:

1. **Postgres** (tabla `rate_limit_counters` con UPSERT atómico).
2. **Redis** (INCR + TTL o script Lua).
3. Mantener el limitador en memoria y exigir afinidad de sesión en el proxy.

## Decisión

Usar **Postgres** como backend compartido del rate limiting durante la Ola 2.5:

- La API ya depende de Postgres para autenticar; no se añade una dependencia
  nueva ni se amplía el presupuesto de RAM.
- El UPSERT `insert ... on conflict` es atómico y serializa correctamente los
  incrementos entre réplicas.
- Las claves se guardan como HMAC-SHA256 (nunca IPs, correos ni tokens en claro)
  y la tabla se limpia de buckets expirados de forma oportunista.
- El limitador en memoria se conserva solo para el límite global de bajo coste
  (20 req/s por IP) y como implementación de pruebas.

## Recomendación: migrar a Redis más adelante

Redis es técnicamente superior para este caso de uso y conviene evaluarlo en una
issue nueva cuando aparezca alguna de las señales listadas más abajo.

### Motivos técnicos

1. **Coste por petición:** cada intento de login/reset añade un `SELECT` o
   `UPSERT` a Postgres. En un pico de credential stuffing, esas escrituras
   compiten con las consultas de autenticación, la rotación de refresh tokens y
   `audit_log`. Redis mantiene los contadores en memoria y evita amplificar la
   carga sobre la base de datos.
2. **TTL nativo:** `INCR` + `EXPIRE` (o un script Lua atómico) elimina la tabla,
   los índices, el `DELETE` de limpieza y el riesgo de filas huérfanas.
3. **Ventanas deslizantes y ráfagas:** Redis permite implementar token bucket o
   sliding window con precisión de milisegundos sin bloquear filas.
4. **Escala horizontal y multi-región:** un Redis compartido mantiene el límite
   global real; Postgres también, pero con más latencia y presión de escritura.
5. **Reutilización de infraestructura:** `infra/compose/compose.yaml` ya define
   `redis:8-alpine` (128 MB) para Asynq cuando la IA de servidor está activa.
   En ese modo el coste marginal de usarlo para rate limiting es casi nulo.

### Motivos para no hacerlo todavía

1. El despliegue de producción actual no tiene Redis; añadirlo implica un
   contenedor, healthcheck, backup/observabilidad y más superficie de ataque.
2. El presupuesto de RAM de la VPS es el factor limitante del proyecto.
3. Con una sola réplica de API, Postgres cubre de sobra los límites actuales.
4. El MVP prioriza cerrar la Ola 2.5 con el mínimo cambio operativo verificable.

### Señales para abrir la issue de Redis

- Más de una réplica de `api` recibiendo tráfico de autenticación sostenido.
- Aumento medible de latencia de escritura en Postgres durante picos de login.
- `rate_limit_counters` supera de forma estable ~100 000 filas o el `DELETE` de
  limpieza aparece en el top de consultas lentas.
- Necesidad de ventanas deslizantes, límites por endpoint a escala o despliegue
  multi-región.
- Incidente de fuerza bruta distribuida que sature la base de datos.

### Ruta de migración

El paquete `internal/platform/ratelimit` define la interfaz `Counter`
(`Increment`, `Peek`, `Reset`, `Cleanup`). Añadir `RedisCounter` con la misma
semántica y cambiar la construcción en `httpapi.New` no requiere tocar handlers,
middlewares ni pruebas de comportamiento. La tabla de Postgres se puede mantener
como fallback y retirarse después de una ventana de observación.

## Consecuencias

- **Positivas:** límites efectivos entre réplicas sin infraestructura nueva;
  auditoría y contadores sin PII; camino claro a Redis.
- **Negativas:** escrituras adicionales en Postgres durante ataques; el límite
  global por proceso sigue siendo local (documentado en `docs/deploy-vps.md`).
- **Seguimiento:** crear issue `perf(security): evaluar Redis para rate limiting
  compartido` cuando se cumpla alguna señal de la lista anterior.
