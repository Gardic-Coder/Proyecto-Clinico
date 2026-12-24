-- Retención y rotación automática de métricas, errores y auditoría (#34).
-- Alineado con ADR 0007, ADR 0019 y privacy.html:
--   - telemetry_events : 90 días
--   - telemetry_errors : 60 días
--   - audit_log        : 180 días
--   - refresh_tokens expirados/revocados > 30 días
--
-- Seguro e idempotente: usa DO blocks para comprobar existencia de tablas
-- y nunca elimina cuentas de usuario ni blobs cifrados Zero-Knowledge.

DO $$
BEGIN
  IF to_regclass('public.telemetry_events') IS NOT NULL THEN
    DELETE FROM telemetry_events
    WHERE created_at < NOW() - INTERVAL '90 days';
  END IF;

  IF to_regclass('public.telemetry_errors') IS NOT NULL THEN
    DELETE FROM telemetry_errors
    WHERE created_at < NOW() - INTERVAL '60 days';
  END IF;

  IF to_regclass('public.audit_log') IS NOT NULL THEN
    DELETE FROM audit_log
    WHERE created_at < NOW() - INTERVAL '180 days';
  END IF;

  IF to_regclass('public.refresh_tokens') IS NOT NULL THEN
    DELETE FROM refresh_tokens
    WHERE expires_at < NOW() - INTERVAL '30 days';
  END IF;
END $$;
