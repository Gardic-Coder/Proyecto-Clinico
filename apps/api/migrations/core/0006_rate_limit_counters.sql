-- Migración core 0006: contadores compartidos para rate limiting (#123).
-- Las claves se guardan hasheadas con HMAC (nunca IPs, correos ni tokens en
-- claro) y las ventanas se reinician de forma atómica con un UPSERT.

create table if not exists rate_limit_counters (
    bucket       text primary key,
    window_start timestamptz not null,
    count        integer not null,
    expires_at   timestamptz not null
);

create index if not exists idx_rate_limit_counters_expires_at
    on rate_limit_counters(expires_at);
