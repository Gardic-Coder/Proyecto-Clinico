package domain

// Códigos públicos de error de un job. Son los únicos valores que pueden
// persistirse en jobs.error y devolverse por GET /v1/jobs/{id}: nunca texto
// libre, rutas, hosts ni fragmentos clínicos.
const (
	JobErrorOCRFailed           = "ocr_failed"
	JobErrorASRFailed           = "asr_failed"
	JobErrorDeIDFailed          = "deid_failed"
	JobErrorDeIDResidualPII     = "deid_residual_pii"
	JobErrorDeIDInvalidResponse = "deid_invalid_response"
	JobErrorArtifactUnavailable = "artifact_unavailable"
	JobErrorUnsupportedKind     = "unsupported_kind"
	JobErrorInvalidOptions      = "invalid_options"
	JobErrorResultInvalid       = "result_invalid"
	JobErrorQueueUnavailable    = "queue_unavailable"
	JobErrorGeneric             = "job_failed"
)

var publicJobErrors = map[string]struct{}{
	JobErrorOCRFailed:           {},
	JobErrorASRFailed:           {},
	JobErrorDeIDFailed:          {},
	JobErrorDeIDResidualPII:     {},
	JobErrorDeIDInvalidResponse: {},
	JobErrorArtifactUnavailable: {},
	JobErrorUnsupportedKind:     {},
	JobErrorInvalidOptions:      {},
	JobErrorResultInvalid:       {},
	JobErrorQueueUnavailable:    {},
	JobErrorGeneric:             {},
}

// PublicJobError normaliza el error de un job a un código estable. Cualquier
// valor desconocido (por ejemplo, una fila antigua con un mensaje crudo) se
// convierte en job_failed para que la API jamás lo exponga.
func PublicJobError(code string) string {
	if code == "" {
		return ""
	}
	if _, ok := publicJobErrors[code]; ok {
		return code
	}
	return JobErrorGeneric
}
