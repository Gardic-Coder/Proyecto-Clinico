-- Limpia errores heredados que pudieran contener texto libre, rutas o PHI.
-- A partir de SEC-06 (#127), jobs.error solo acepta códigos públicos estables.

update jobs
set error = 'job_failed'
where error is not null
  and error <> ''
  and error not in (
    'ocr_failed',
    'asr_failed',
    'deid_failed',
    'deid_residual_pii',
    'deid_invalid_response',
    'artifact_unavailable',
    'unsupported_kind',
    'invalid_options',
    'result_invalid',
    'queue_unavailable',
    'job_failed'
  );
