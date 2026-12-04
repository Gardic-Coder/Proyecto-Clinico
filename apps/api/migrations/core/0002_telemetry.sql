-- Tablas de telemetría estrictamente PII-free (ADR 0007 / Issue #12).
-- Sin columnas de texto clínico, sin IPs en claro y con desvinculación
-- automática (ON DELETE SET NULL) al borrar una cuenta en DELETE /v1/me.

create table if not exists telemetry_events (
    event_id     uuid primary key,
    user_id      uuid references users(id) on delete set null,
    event_name   text not null,
    occurred_at  timestamptz not null,
    received_at  timestamptz not null default now(),
    app_version  text not null,
    build_number integer not null check (build_number >= 1),
    platform     text not null check (platform in ('android', 'ios')),
    os_major     text not null,
    ram_bucket   text not null check (ram_bucket in ('lt_4gb', '4_6gb', '6_8gb', '8_12gb', 'gt_12gb', 'unknown')),
    properties   jsonb not null default '{}'::jsonb
);
create index if not exists telemetry_events_received_idx
    on telemetry_events(received_at desc);
create index if not exists telemetry_events_name_occurred_idx
    on telemetry_events(event_name, occurred_at desc);
create index if not exists telemetry_events_user_idx
    on telemetry_events(user_id) where user_id is not null;

create table if not exists telemetry_errors (
    error_id       uuid primary key,
    user_id        uuid references users(id) on delete set null,
    occurred_at    timestamptz not null,
    received_at    timestamptz not null default now(),
    app_version    text not null,
    build_number   integer not null check (build_number >= 1),
    os_version     text not null,
    device_model   text not null,
    screen_route   text not null,
    error_code     text not null,
    exception_type text not null,
    stack_trace    text not null,
    fingerprint    text not null
);
create index if not exists telemetry_errors_received_idx
    on telemetry_errors(received_at desc);
create index if not exists telemetry_errors_fingerprint_idx
    on telemetry_errors(fingerprint, occurred_at desc);
create index if not exists telemetry_errors_code_occurred_idx
    on telemetry_errors(error_code, occurred_at desc);
create index if not exists telemetry_errors_user_idx
    on telemetry_errors(user_id) where user_id is not null;
