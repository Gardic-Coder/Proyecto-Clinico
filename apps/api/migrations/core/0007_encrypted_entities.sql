-- Almacén Zero-Knowledge de blobs cifrados para sincronización del modelo v2 (#253).
-- Invariante: metadatos mínimos únicamente; SIN título, SIN texto clínico,
-- SIN índices buscables de contenido y SIN claves de contenido en el servidor.

create table if not exists encrypted_entities (
    user_id     uuid        not null references users(id) on delete cascade,
    entity_type text        not null check (entity_type in ('patient', 'encounter', 'note', 'fragment', 'template', 'anchor')),
    entity_id   text        not null check (length(entity_id) between 1 and 128),
    version     bigint      not null check (version >= 1),
    key_version integer     not null check (key_version >= 1),
    ciphertext  bytea       not null,
    iv          bytea       not null check (octet_length(iv) = 12),
    auth_tag    bytea       not null check (octet_length(auth_tag) = 16),
    size_bytes  integer     not null check (size_bytes >= 0),
    updated_at  timestamptz not null default now(),
    deleted_at  timestamptz,
    seq         bigserial   not null unique,
    primary key (user_id, entity_type, entity_id)
);

-- Índice estrictamente por propietario y secuencia para paginación por cursor (anti-IDOR).
create index if not exists idx_encrypted_entities_user_seq
    on encrypted_entities (user_id, seq);

-- Índice parcial para purga periódica de tombstones según política de retención.
create index if not exists idx_encrypted_entities_deleted_at
    on encrypted_entities (deleted_at)
    where deleted_at is not null;
