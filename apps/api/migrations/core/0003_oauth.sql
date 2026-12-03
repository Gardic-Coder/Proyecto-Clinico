-- Soporte para identidades federadas OAuth (Google) en el backend MVP (#53).
-- Permite cuentas OAuth-only (`password_hash` nullable) sin auto-link sobre
-- cuentas existentes con contraseña.

alter table users
    alter column password_hash drop not null;

create table if not exists auth_identities (
    id         uuid primary key default gen_random_uuid(),
    user_id    uuid not null references users(id) on delete cascade,
    provider   text not null check (provider in ('google')),
    subject    text not null,
    email      text not null,
    created_at timestamptz not null default now(),
    unique (provider, subject)
);

create index if not exists auth_identities_user_idx on auth_identities(user_id);
