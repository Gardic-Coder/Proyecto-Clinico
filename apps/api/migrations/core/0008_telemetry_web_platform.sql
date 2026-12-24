-- Habilita platform='web' (PWA) en telemetría PII-free (#35 / Épica 7).

alter table telemetry_events
    drop constraint if exists telemetry_events_platform_check;

alter table telemetry_events
    add constraint telemetry_events_platform_check
    check (platform in ('android', 'ios', 'web'));
