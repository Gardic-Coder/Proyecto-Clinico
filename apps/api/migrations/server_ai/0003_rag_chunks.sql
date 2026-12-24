-- Servicio RAG de servidor con pgvector y citas verificables (#228).
-- No almacena consultas de usuarios ni PHI: solo fragmentos de guías clínicas
-- con licencia comercial verificada y metadatos de citación.

create extension if not exists vector;

create table if not exists rag_chunks (
    chunk_id     text primary key,
    source_id    text not null,
    source_title text not null,
    license      text not null,
    specialty    text not null,
    pathology    text not null default '',
    page         integer not null check (page >= 1),
    content      text not null,
    embedding    vector(384) not null,
    updated_at   timestamptz not null default now()
);

create index if not exists idx_rag_chunks_specialty_pathology
    on rag_chunks (specialty, pathology);

create index if not exists idx_rag_chunks_embedding_cosine
    on rag_chunks using hnsw (embedding vector_cosine_ops);
