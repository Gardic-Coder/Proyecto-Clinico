-- PostgreSQL 13+ incluye gen_random_uuid() en el core. No se instala pgcrypto
-- para evitar carreras de CREATE EXTENSION cuando los tests de integración
-- aplican migraciones en paralelo sobre la misma base.

create table if not exists users (
    id            uuid primary key default gen_random_uuid(),
    email         text not null unique,
    password_hash text not null,
    created_at    timestamptz not null default now(),
    disabled_at   timestamptz
);

create table if not exists refresh_tokens (
    id         uuid primary key default gen_random_uuid(),
    user_id    uuid not null references users(id) on delete cascade,
    token_hash text not null unique,
    expires_at timestamptz not null,
    revoked_at timestamptz,
    created_at timestamptz not null default now()
);
create index if not exists refresh_tokens_user_idx on refresh_tokens(user_id);

create table if not exists audit_log (
    id         bigserial primary key,
    actor_id   uuid,
    action     text not null,
    resource   text,
    ip_hash    text,
    detail     jsonb not null default '{}'::jsonb,
    created_at timestamptz not null default now()
);
create index if not exists audit_log_created_idx on audit_log(created_at desc);
