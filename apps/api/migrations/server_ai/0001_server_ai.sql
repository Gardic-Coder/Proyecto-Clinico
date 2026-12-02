-- Tablas opcionales de IA en servidor (dormidas en el MVP local-first).
-- Solo se aplican cuando SERVER_AI_ENABLED=true (ver docs/adr/0008-recorte-backend-mvp.md).

create table if not exists jobs (
    id            uuid primary key,
    user_id       uuid not null references users(id) on delete cascade,
    kind          text not null check (kind in ('ocr', 'asr')),
    status        text not null check (status in ('queued', 'processing', 'done', 'failed')) default 'queued',
    -- Solo la extensión: el nombre original puede contener el nombre del paciente.
    ext           text not null,
    content_type  text not null,
    size_bytes    bigint not null,
    object_key    text not null,
    options       jsonb not null default '{}'::jsonb,
    result        jsonb,
    error         text,
    model_name    text,
    model_version text,
    latency_ms    int,
    created_at    timestamptz not null default now(),
    updated_at    timestamptz not null default now(),
    expires_at    timestamptz not null default now() + interval '1 hour'
);
create index if not exists jobs_user_created_idx on jobs(user_id, created_at desc);
create index if not exists jobs_expires_idx on jobs(expires_at);

-- Mapeo reversible de la redacción (puerta 2). Cifrado, TTL corto, nunca en logs.
create table if not exists job_mappings (
    job_id     uuid primary key references jobs(id) on delete cascade,
    ciphertext bytea not null,
    expires_at timestamptz not null
);

create table if not exists deid_events (
    id         bigserial primary key,
    job_id     uuid not null references jobs(id) on delete cascade,
    mode       text not null,
    entities   jsonb not null default '[]'::jsonb,
    total      int not null default 0,
    latency_ms int not null default 0,
    created_at timestamptz not null default now()
);
create index if not exists deid_events_job_idx on deid_events(job_id);
